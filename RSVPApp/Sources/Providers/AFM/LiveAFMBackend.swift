import Foundation
import FoundationModels
import RSVPCore
import Security

/// The real FoundationModels calls. Everything specific to macOS 27 (`PrivateCloudComputeLanguageModel`,
/// `LanguageModelError`) stays behind `#available(macOS 27.0, *)`, so the app deploys to macOS 26.4.
/// There is no unit test for this type on purpose: each method is one live model call. The opt-in
/// benchmark in AFMLiveBenchmarkTests exercises it.
struct LiveAFMBackend: AFMBackend {
    static let privateCloudComputeEntitlement = "com.apple.developer.private-cloud-compute"

    private let hasCloudEntitlement: @Sendable () -> Bool

    init(hasCloudEntitlement: @escaping @Sendable () -> Bool = LiveAFMBackend.hasPrivateCloudComputeEntitlement) {
        self.hasCloudEntitlement = hasCloudEntitlement
    }

    static func hasPrivateCloudComputeEntitlement() -> Bool {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        let value = SecTaskCopyValueForEntitlement(task, privateCloudComputeEntitlement as CFString, nil)
        return (value as? Bool) == true
    }

    var onDeviceContextSize: Int {
        SystemLanguageModel.default.contextSize
    }

    var isMacOS27OrLater: Bool {
        if #available(macOS 27.0, *) { return true }
        return false
    }

    func onDeviceAvailability() -> AFMOnDeviceAvailability {
        switch SystemLanguageModel.default.availability {
        case .available:
            return .available
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible: return .deviceNotEligible
            case .appleIntelligenceNotEnabled: return .appleIntelligenceNotEnabled
            case .modelNotReady: return .modelNotReady
            @unknown default: return .unknown
            }
        }
    }

    func supportsOnDeviceLanguage(_ language: ResolvedLanguage) -> Bool {
        let wanted = Locale.Language(identifier: language.rawValue).languageCode
        return SystemLanguageModel.default.supportedLanguages.contains { $0.languageCode == wanted }
    }

    func supportsCloudLanguage(_ language: ResolvedLanguage) async -> Bool {
        guard #available(macOS 27.0, *) else { return false }
        let wanted = Locale.Language(identifier: language.rawValue).languageCode
        // When the list cannot be read, let the model decide: it fails with an explicit language error.
        guard let languages = try? await PrivateCloudComputeLanguageModel().supportedLanguages else { return true }
        return languages.contains { $0.languageCode == wanted }
    }

    func cloudStatus() async -> AFMCloudStatus {
        guard #available(macOS 27.0, *) else {
            return .unavailable(reason: "macOS 27 or later is required")
        }
        guard hasCloudEntitlement() else {
            return .missingEntitlement
        }
        let model = PrivateCloudComputeLanguageModel()
        switch model.availability {
        case .available:
            break
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible: return .unavailable(reason: "device not eligible")
            case .systemNotReady: return .unavailable(reason: "system not ready")
            @unknown default: return .unavailable(reason: "unavailable")
            }
        }

        let quota = model.quotaUsage
        if quota.isLimitReached {
            return .quotaReached(resetAt: quota.resetDate)
        }
        do {
            return .available(contextSize: try await model.contextSize)
        } catch {
            return .unavailable(reason: "context size unknown")
        }
    }

    func onDeviceTokenCount(_ text: String) async throws -> Int {
        do {
            return try await SystemLanguageModel.default.tokenCount(for: text)
        } catch {
            throw AFMErrorMapper.map(error, target: .onDevice)
        }
    }

    func generateText(_ request: AFMGenerationRequest) async throws -> String {
        do {
            switch request.target {
            case .onDevice:
                let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: request.instructions)
                return try await session.respond(to: request.prompt).content
            case .cloud:
                guard #available(macOS 27.0, *) else { throw AIError.other("macOS 27 or later is required") }
                let session = LanguageModelSession(model: PrivateCloudComputeLanguageModel(), instructions: request.instructions)
                return try await session.respond(to: request.prompt).content
            }
        } catch {
            throw AFMErrorMapper.map(error, target: request.target, cloudResetDate: Self.cloudResetDate)
        }
    }

    func generateQuiz(_ request: AFMGenerationRequest, maximumQuestionCount: Int) async throws -> [QuizQuestion] {
        do {
            let output: AFMQuizOutput
            switch request.target {
            case .onDevice:
                let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: request.instructions)
                output = try await session.respond(to: request.prompt, generating: AFMQuizOutput.self).content
            case .cloud:
                guard #available(macOS 27.0, *) else { throw AIError.other("macOS 27 or later is required") }
                let session = LanguageModelSession(model: PrivateCloudComputeLanguageModel(), instructions: request.instructions)
                output = try await session.respond(to: request.prompt, generating: AFMQuizOutput.self).content
            }
            return output.candidateQuestions(limit: maximumQuestionCount)
        } catch {
            throw AFMErrorMapper.map(error, target: request.target, cloudResetDate: Self.cloudResetDate)
        }
    }

    /// Where the cloud quota is lifted, read only after the model reported a rate limit without a date.
    private static func cloudResetDate() -> Date? {
        guard #available(macOS 27.0, *) else { return nil }
        return PrivateCloudComputeLanguageModel().quotaUsage.resetDate
    }
}
