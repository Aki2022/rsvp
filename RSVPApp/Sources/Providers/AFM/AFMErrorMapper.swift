import Foundation
import FoundationModels
import RSVPCore

/// Maps every FoundationModels failure into the shared `AIError` categories.
/// `CancellationError` is returned unchanged so cancelling never shows as a failure.
///
/// `LanguageModelSession.GenerationError` exists on macOS 26 and is deprecated from macOS 27; the macOS 27
/// errors (`LanguageModelError`, `PrivateCloudComputeLanguageModel.Error`, ...) are only touched inside
/// `#available(macOS 27.0, *)` so the app still builds and runs with a macOS 26.4 deployment target.
enum AFMErrorMapper {
    static func map(
        _ error: Error,
        target: AFMModelTarget,
        cloudResetDate: () -> Date? = { nil }
    ) -> Error {
        if error is CancellationError { return error }
        if let aiError = error as? AIError { return aiError }

        if let urlError = error as? URLError {
            return urlError.code == .cancelled ? CancellationError() : AIError.networkOrTimeout
        }
        if let generationError = error as? LanguageModelSession.GenerationError {
            return mapGenerationError(generationError)
        }
        if #available(macOS 27.0, *), let mapped = mapMacOS27Error(error, target: target, cloudResetDate: cloudResetDate) {
            return mapped
        }
        return AIError.other(String(describing: type(of: error)))
    }

    private static func mapGenerationError(_ error: LanguageModelSession.GenerationError) -> AIError {
        switch error {
        case .exceededContextWindowSize:
            return .contextExceeded
        case .guardrailViolation, .refusal:
            return .contentRestricted
        case .unsupportedLanguageOrLocale:
            return .unsupportedLanguage
        case .rateLimited:
            // The on-device error carries no reset date.
            return .rateLimited(resetAt: nil)
        case .assetsUnavailable:
            return .other("The on-device model assets are unavailable.")
        case .unsupportedGuide:
            return .other("The structured output guide is not supported.")
        case .decodingFailure:
            return .other("The model output could not be decoded.")
        case .concurrentRequests:
            return .other("The model is already handling a request.")
        @unknown default:
            return .other("Unknown on-device generation error.")
        }
    }

    @available(macOS 27.0, *)
    private static func mapMacOS27Error(
        _ error: Error,
        target: AFMModelTarget,
        cloudResetDate: () -> Date?
    ) -> AIError? {
        if let modelError = error as? LanguageModelError {
            switch modelError {
            case .contextSizeExceeded:
                return .contextExceeded
            case .guardrailViolation, .refusal:
                return .contentRestricted
            case .unsupportedLanguageOrLocale:
                return .unsupportedLanguage
            case .rateLimited(let limited):
                return .rateLimited(resetAt: limited.resetDate ?? (target == .cloud ? cloudResetDate() : nil))
            case .timeout:
                return .networkOrTimeout
            case .unsupportedCapability:
                return .other("The model does not support a requested capability.")
            case .unsupportedTranscriptContent:
                return .other("The model does not support the transcript content.")
            case .unsupportedGenerationGuide:
                return .other("The structured output guide is not supported.")
            @unknown default:
                return .other("Unknown language model error.")
            }
        }
        if let cloudError = error as? PrivateCloudComputeLanguageModel.Error {
            switch cloudError {
            case .networkFailure, .serviceUnavailable:
                return .networkOrTimeout
            case .quotaLimitReached(let reached):
                return .rateLimited(resetAt: reached.resetDate ?? cloudResetDate())
            @unknown default:
                return .other("Unknown cloud model error.")
            }
        }
        if let systemError = error as? SystemLanguageModel.Error {
            switch systemError {
            case .assetsUnavailable:
                return .other("The on-device model assets are unavailable.")
            @unknown default:
                return .other("Unknown on-device model error.")
            }
        }
        if error is LanguageModelSession.Error {
            return .other("The model is already handling a request.")
        }
        return nil
    }
}
