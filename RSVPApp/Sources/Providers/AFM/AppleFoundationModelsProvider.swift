import Foundation
import RSVPCore

/// Apple Foundation Models adapter: the on-device model by default, Apple's cloud model when the text
/// does not fit and the user allowed sending it, and on-device splitting otherwise.
///
/// Order, per ADR-20261212-rsvp-llm-provider-adapters:
/// 1. fits the on-device window -> on-device;
/// 2. otherwise cloud model, if sending is on, macOS 27+, available and the user consented;
/// 3. otherwise summary and quiz are split and run on-device; a diagram is declined with a reason.
/// Nothing is sent off the device before consent, and a declined consent is never worked around.
final class AppleFoundationModelsProvider: AIProvider {
    let kind: AIProviderKind = .appleFoundationModels

    private let backend: any AFMBackend
    private let usage: AFMUsageCounter
    private let configuration: AFMConfiguration
    private let cloudEnabled: @Sendable () -> Bool
    private let cloudConsentGranted: @Sendable () -> Bool
    private let requestCloudConsent: @Sendable () async -> Bool
    private let uiLanguage: @Sendable () -> ResolvedLanguage
    private let consentGrantedThisSession = AFMLockedValue(false)

    /// - Parameters:
    ///   - cloudEnabled: the "send to the cloud model" setting, read at every request.
    ///   - cloudConsentGranted: whether the user already agreed to the first send (persisted by the app).
    ///   - requestCloudConsent: shows the explanation and returns the answer; persisting a yes is the caller's job.
    init(
        backend: any AFMBackend = LiveAFMBackend(),
        usage: AFMUsageCounter = AFMUsageCounter(),
        configuration: AFMConfiguration = AFMConfiguration(),
        cloudEnabled: @escaping @Sendable () -> Bool,
        cloudConsentGranted: @escaping @Sendable () -> Bool = { false },
        requestCloudConsent: @escaping @Sendable () async -> Bool,
        uiLanguage: @escaping @Sendable () -> ResolvedLanguage = { AppLanguage.system.resolvedLanguage() }
    ) {
        self.backend = backend
        self.usage = usage
        self.configuration = configuration
        self.cloudEnabled = cloudEnabled
        self.cloudConsentGranted = cloudConsentGranted
        self.requestCloudConsent = requestCloudConsent
        self.uiLanguage = uiLanguage
    }

    var usageCounter: AFMUsageCounter { usage }

    // MARK: - Availability

    func availability() async -> ProviderAvailability {
        switch backend.onDeviceAvailability() {
        case .available:
            return .available
        case let unavailable:
            return .unavailable(reason: AFMMessages.onDeviceUnavailable(unavailable, language: uiLanguage()))
        }
    }

    /// Whether the on-device model lists `language` as supported.
    func supportsLanguage(_ language: ResolvedLanguage) -> Bool {
        backend.supportsOnDeviceLanguage(language)
    }

    // MARK: - Generation

    func generate(_ request: AIRequest) async throws -> String {
        try Task.checkCancellation()
        do {
            return try await route(request)
        } catch {
            let mapped = AFMErrorMapper.map(error, target: .onDevice)
            throw Task.isCancelled && !(mapped is CancellationError) ? CancellationError() : mapped
        }
    }

    private func route(_ request: AIRequest) async throws -> String {
        let language = request.language
        let source = TextCleaner.removingURLs(from: request.sourceText)
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AIError.other(AFMMessages.emptySource(language: uiLanguage()))
        }

        // Token counting needs the on-device model, so it must be usable for every route.
        let onDevice = backend.onDeviceAvailability()
        guard onDevice == .available else {
            throw AIError.other(AFMMessages.onDeviceUnavailable(onDevice, language: uiLanguage()))
        }

        let tokensPerCharacter = try await measureTokensPerCharacter(source)
        let pipeline = AFMPipeline(
            backend: backend,
            usage: usage,
            configuration: configuration,
            request: request,
            tokensPerCharacter: tokensPerCharacter,
            messageLanguage: uiLanguage()
        )
        let onDeviceBudget = AFMTargetBudget(target: .onDevice, contextSize: backend.onDeviceContextSize, safetyFactor: 1.0)

        let fitsOnDevice = try await fitsOnDevice(source, request: request, budget: onDeviceBudget)
        var cloud = CloudDecision.notNeeded
        if request.feature == .diagram || !fitsOnDevice {
            cloud = try await decideCloud(language: language)
        }

        let decision = AFMRoutePolicy.decide(
            feature: request.feature,
            fitsOnDevice: fitsOnDevice,
            cloudEnabled: cloud.enabled,
            isMacOS27OrLater: cloud.isMacOS27OrLater,
            cloudAvailable: cloud.usable
        )

        switch decision {
        case .onDevice, .onDeviceChunked:
            guard backend.supportsOnDeviceLanguage(language) else { throw AIError.unsupportedLanguage }
            return try await run(request, source: source, pipeline: pipeline, budget: onDeviceBudget)
        case .cloud:
            guard case .available(let contextSize) = cloud.status else { throw AIError.other("cloud unavailable") }
            guard await backend.supportsCloudLanguage(language) else { throw AIError.unsupportedLanguage }
            let cloudBudget = AFMTargetBudget(target: .cloud, contextSize: contextSize, safetyFactor: configuration.cloudTokenSafetyFactor)
            return try await run(request, source: source, pipeline: pipeline, budget: cloudBudget)
        case .declinedDiagramCloudUnavailable:
            throw diagramDeclined(cloud, language: uiLanguage())
        }
    }

    private func run(_ request: AIRequest, source: String, pipeline: AFMPipeline, budget: AFMTargetBudget) async throws -> String {
        switch request.feature {
        case .summary:
            return try await pipeline.summarize(source, budget: budget)
        case .quiz:
            let target = min(max(request.targetQuizCount, 1), Quiz.maximumQuestionCount)
            let batches = try await pipeline.quizBatches(source, count: target, budget: budget)
            switch QuizQuestionDeduplicator.merge(batches, targetCount: target) {
            case .failure(.insufficient(let generated)):
                throw AIError.other(AFMMessages.insufficientQuestions(generated: generated, language: uiLanguage()))
            case .success(let questions):
                do {
                    return try AFMQuizValidation.validatedJSON(for: questions)
                } catch {
                    throw AIError.other(AFMMessages.invalidQuiz(language: uiLanguage()))
                }
            }
        case .diagram:
            return try await pipeline.diagram(source, budget: budget)
        }
    }

    // MARK: - Routing inputs

    private func measureTokensPerCharacter(_ source: String) async throws -> Double {
        let tokens: Int
        do {
            tokens = try await backend.onDeviceTokenCount(source)
        } catch {
            let mapped = AFMErrorMapper.map(error, target: .onDevice)
            guard let aiError = mapped as? AIError, aiError == .contextExceeded else { throw mapped }
            tokens = AFMTokenEstimator.estimate(source)
        }
        return Double(tokens) / Double(max(1, source.count))
    }

    private func fitsOnDevice(_ source: String, request: AIRequest, budget: AFMTargetBudget) async throws -> Bool {
        let instructions: String
        let headroom: Int
        switch request.feature {
        case .summary:
            instructions = AFMPromptBuilder.summaryInstructions(userPrompt: request.userPrompt, language: request.language, stage: .single)
            headroom = configuration.outputHeadroom(feature: .summary, target: .onDevice, questionCount: 0)
        case .quiz:
            let count = min(max(request.targetQuizCount, 1), Quiz.maximumQuestionCount)
            instructions = AFMPromptBuilder.quizInstructions(userPrompt: request.userPrompt, language: request.language, maximumQuestions: count)
            headroom = configuration.outputHeadroom(feature: .quiz, target: .onDevice, questionCount: count)
        case .diagram:
            // Never generated on-device; the policy ignores this value for diagrams.
            return false
        }

        let tokens: Int
        do {
            tokens = try await backend.onDeviceTokenCount(instructions + "\n\n" + source)
        } catch {
            let mapped = AFMErrorMapper.map(error, target: .onDevice)
            guard let aiError = mapped as? AIError, aiError == .contextExceeded else { throw mapped }
            return false
        }
        return tokens + headroom <= budget.contextSize
    }

    private struct CloudDecision {
        var enabled = false
        var isMacOS27OrLater = false
        var status: AFMCloudStatus?
        var consentDeclined = false

        static let notNeeded = CloudDecision()

        var usable: Bool {
            guard enabled, isMacOS27OrLater, !consentDeclined, case .available? = status else { return false }
            return true
        }
    }

    /// Resolves everything the cloud route depends on. Consent is asked only when the cloud model is
    /// otherwise usable, so a user who turned sending off, or runs macOS 26, is never prompted.
    private func decideCloud(language: ResolvedLanguage) async throws -> CloudDecision {
        var decision = CloudDecision()
        decision.enabled = cloudEnabled()
        decision.isMacOS27OrLater = backend.isMacOS27OrLater
        guard decision.enabled, decision.isMacOS27OrLater else { return decision }

        try Task.checkCancellation()
        decision.status = await backend.cloudStatus()
        guard case .available? = decision.status else { return decision }

        if !(await resolveConsent()) {
            decision.consentDeclined = true
        }
        try Task.checkCancellation()
        return decision
    }

    private func resolveConsent() async -> Bool {
        if consentGrantedThisSession.value || cloudConsentGranted() { return true }
        let granted = await requestCloudConsent()
        if granted { consentGrantedThisSession.withValue { $0 = true } }
        return granted
    }

    private func diagramDeclined(_ cloud: CloudDecision, language: ResolvedLanguage) -> AIError {
        if !cloud.enabled {
            return .other(AFMMessages.diagramDeclined(.cloudSendingOff, language: language))
        }
        if !cloud.isMacOS27OrLater {
            return .other(AFMMessages.diagramDeclined(.needsMacOS27, language: language))
        }
        if cloud.consentDeclined {
            return .other(AFMMessages.diagramDeclined(.consentDeclined, language: language))
        }
        switch cloud.status {
        case .quotaReached(let resetAt)?:
            return .rateLimited(resetAt: resetAt)
        case .missingEntitlement?:
            return .other(AFMMessages.diagramDeclined(.missingCloudEntitlement, language: language))
        case .unavailable(let reason)?:
            return .other(AFMMessages.diagramDeclined(.cloudUnavailable(reason), language: language))
        default:
            return .other(AFMMessages.diagramDeclined(.cloudUnavailable("unknown"), language: language))
        }
    }
}
