import Foundation
import RSVPCore

/// Which Apple model a generation call runs on.
enum AFMModelTarget: Equatable, Sendable {
    case onDevice
    case cloud
}

enum AFMOnDeviceAvailability: Equatable, Sendable {
    case available
    case deviceNotEligible
    case appleIntelligenceNotEnabled
    case modelNotReady
    case unknown
}

enum AFMCloudStatus: Equatable, Sendable {
    /// The cloud model can be used; `contextSize` is its window in tokens (input plus output).
    case available(contextSize: Int)
    /// This build lacks Apple's managed `com.apple.developer.private-cloud-compute` entitlement.
    case missingEntitlement
    case unavailable(reason: String)
    /// The usage quota is exhausted; `resetAt` is when it is lifted, when known.
    case quotaReached(resetAt: Date?)
}

struct AFMGenerationRequest: Equatable, Sendable {
    /// App-owned instructions (editable content prompt plus the non-editable output contract).
    let instructions: String
    /// The text to work on. Kept apart from the instructions so copied text cannot rewrite them.
    let prompt: String
    let target: AFMModelTarget
}

/// The low-level model calls. The live implementation talks to FoundationModels; tests inject a fake,
/// so routing, consent, retries, chunking, deduplication, cancellation and error mapping are verified
/// without any live model call.
protocol AFMBackend: Sendable {
    var onDeviceContextSize: Int { get }
    var isMacOS27OrLater: Bool { get }

    func onDeviceAvailability() -> AFMOnDeviceAvailability
    func supportsOnDeviceLanguage(_ language: ResolvedLanguage) -> Bool
    func supportsCloudLanguage(_ language: ResolvedLanguage) async -> Bool
    func cloudStatus() async -> AFMCloudStatus

    /// Token count of `text` on the on-device model. Also the estimate base for the cloud model,
    /// which has no counting API.
    func onDeviceTokenCount(_ text: String) async throws -> Int

    func generateText(_ request: AFMGenerationRequest) async throws -> String
    /// Structured quiz generation. Returns at most `maximumQuestionCount` candidate questions.
    func generateQuiz(_ request: AFMGenerationRequest, maximumQuestionCount: Int) async throws -> [QuizQuestion]
}

/// A tiny lock-protected value box.
final class AFMLockedValue<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value

    init(_ value: Value) {
        storage = value
    }

    func withValue<Result>(_ body: (inout Value) -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return body(&storage)
    }

    var value: Value { withValue { $0 } }
}

/// Exact count of generation calls, shared with the benchmark so the cloud-call ceiling is enforced
/// and reported from one source. Token counting is not a generation call and is not counted.
final class AFMUsageCounter: Sendable {
    struct Snapshot: Equatable, Sendable {
        var onDeviceCalls = 0
        var cloudCalls = 0
    }

    let cloudCallCeiling: Int?
    private let state = AFMLockedValue(Snapshot())

    init(cloudCallCeiling: Int? = nil) {
        self.cloudCallCeiling = cloudCallCeiling
    }

    var snapshot: Snapshot { state.value }
    var onDeviceCalls: Int { snapshot.onDeviceCalls }
    var cloudCalls: Int { snapshot.cloudCalls }

    /// Records one call about to be made. Returns false, recording nothing, when the cloud ceiling
    /// would be exceeded: the caller must then not send anything.
    func reserve(_ target: AFMModelTarget) -> Bool {
        state.withValue { snapshot in
            switch target {
            case .onDevice:
                snapshot.onDeviceCalls += 1
                return true
            case .cloud:
                if let ceiling = cloudCallCeiling, snapshot.cloudCalls >= ceiling {
                    return false
                }
                snapshot.cloudCalls += 1
                return true
            }
        }
    }

    func reset() {
        state.withValue { $0 = Snapshot() }
    }
}

/// Tunable budgets. The window sizes come from the models; these are the reserves around them.
struct AFMConfiguration: Equatable, Sendable {
    /// Tokens kept free for a summary written on-device.
    var onDeviceSummaryOutputTokens = 900
    var cloudSummaryOutputTokens = 1_500
    /// Guided generation adds the schema to the prompt; this reserves it plus the per-question output.
    var quizSchemaTokens = 450
    var quizTokensPerQuestion = 180
    var diagramOutputTokens = 8_000
    /// The cloud model has no token counter, so its estimate is the on-device count times this margin.
    var cloudTokenSafetyFactor = 1.3
    /// Sections are sized to this share of the available budget, leaving room for estimate error.
    var sectionFillRatio = 0.85
    var minimumSplittableCharacters = 40
    var maximumReduceRounds = 8
    var maximumQuestionsPerSection = 4
    var maximumSplitDepth = 12

    func outputHeadroom(feature: PromptFeature, target: AFMModelTarget, questionCount: Int) -> Int {
        switch feature {
        case .summary:
            return target == .cloud ? cloudSummaryOutputTokens : onDeviceSummaryOutputTokens
        case .quiz:
            return quizSchemaTokens + max(1, questionCount) * quizTokensPerQuestion
        case .diagram:
            return diagramOutputTokens
        }
    }
}

/// Used only when the token counter itself refuses a text because it is far too large.
enum AFMTokenEstimator {
    static func estimate(_ text: String) -> Int {
        var wide = 0
        var narrow = 0
        for scalar in text.unicodeScalars {
            if scalar.isASCII { narrow += 1 } else { wide += 1 }
        }
        // Deliberately pessimistic: one token per non-ASCII character, 0.4 per ASCII character.
        return wide + Int((Double(narrow) * 0.4).rounded(.up))
    }
}
