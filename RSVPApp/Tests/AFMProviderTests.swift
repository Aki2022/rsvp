import FoundationModels
import RSVPCore
import XCTest
@testable import RSVPClipboard

// MARK: - Test doubles

/// Directory prefixes that would identify a machine or a person; built from parts so this file itself carries none.
private enum AFMPrivacyPatterns {
    static let localPathPrefixes = ["Users", "home"].map { "/" + $0 + "/" }
    static let emailPattern = #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#

    static func containsLocalPath(_ text: String) -> Bool {
        localPathPrefixes.contains { text.contains($0) }
    }

    static func redact(_ text: String) -> String {
        var cleaned = TextCleaner.removingURLs(from: text)
        for pattern in [emailPattern, "/(?:" + ["Users", "home", "private", "var"].joined(separator: "|") + ")/[^\\s]*"] {
            cleaned = cleaned.replacingOccurrences(of: pattern, with: "[redacted]", options: .regularExpression)
        }
        return cleaned.replacingOccurrences(of: "\n", with: " ")
    }
}

/// A backend with no model behind it. Token counts are `characters * tokensPerCharacter`, so routing is
/// deterministic, and every generation call is recorded for the assertions.
final class FakeAFMBackend: AFMBackend, @unchecked Sendable {
    struct Call: Equatable {
        enum Kind: Equatable { case text, quiz }
        let kind: Kind
        let request: AFMGenerationRequest
        let maximumQuestionCount: Int?
    }

    var onDeviceContextSize = 4_096
    var isMacOS27OrLater = true
    var onDeviceState: AFMOnDeviceAvailability = .available
    var onDeviceLanguages: Set<ResolvedLanguage> = [.japanese, .english]
    var cloudLanguages: Set<ResolvedLanguage> = [.japanese, .english]
    var cloud: AFMCloudStatus = .available(contextSize: 32_768)
    var tokensPerCharacter = 1.0
    var tokenCountError: Error?

    /// Default behaviors; tests replace them.
    var textHandler: @Sendable (AFMGenerationRequest, Int) throws -> String = { _, index in "summary \(index)" }
    var quizHandler: @Sendable (AFMGenerationRequest, Int) throws -> [QuizQuestion] = { _, _ in [] }

    private let log = AFMLockedValue<[Call]>([])
    private(set) var tokenCountCalls = 0

    var calls: [Call] { log.value }
    var textCalls: [Call] { calls.filter { $0.kind == .text } }
    var quizCalls: [Call] { calls.filter { $0.kind == .quiz } }
    func calls(on target: AFMModelTarget) -> [Call] { calls.filter { $0.request.target == target } }

    func onDeviceAvailability() -> AFMOnDeviceAvailability { onDeviceState }
    func supportsOnDeviceLanguage(_ language: ResolvedLanguage) -> Bool { onDeviceLanguages.contains(language) }
    func supportsCloudLanguage(_ language: ResolvedLanguage) async -> Bool { cloudLanguages.contains(language) }
    func cloudStatus() async -> AFMCloudStatus { cloud }

    func onDeviceTokenCount(_ text: String) async throws -> Int {
        tokenCountCalls += 1
        if let tokenCountError { throw tokenCountError }
        return Int((Double(text.count) * tokensPerCharacter).rounded(.up))
    }

    func generateText(_ request: AFMGenerationRequest) async throws -> String {
        let index = log.withValue { calls -> Int in
            calls.append(Call(kind: .text, request: request, maximumQuestionCount: nil))
            return calls.count
        }
        return try textHandler(request, index)
    }

    func generateQuiz(_ request: AFMGenerationRequest, maximumQuestionCount: Int) async throws -> [QuizQuestion] {
        let index = log.withValue { calls -> Int in
            calls.append(Call(kind: .quiz, request: request, maximumQuestionCount: maximumQuestionCount))
            return calls.count
        }
        return try quizHandler(request, index)
    }
}

private func makeQuestion(_ text: String) -> QuizQuestion {
    QuizQuestion(
        question: text,
        choices: QuizChoices(a: "\(text) A", b: "\(text) B", c: "\(text) C"),
        correctAnswer: .a,
        explanation: "\(text) の解説"
    )
}

/// Paragraphs of repeated sentences, each starting with a unique marker so a section can be traced back.
private func makeSource(paragraphs: Int, sentencesPerParagraph: Int = 10) -> String {
    (1...paragraphs).map { index in
        "段落\(index)。" + String(repeating: "これは検証用の文です。", count: sentencesPerParagraph)
    }.joined(separator: "\n\n")
}

private let validDiagramHTML = "<!DOCTYPE html><html><head><title>t</title></head><body><p>図</p></body></html>"

private struct Harness {
    let backend = FakeAFMBackend()
    let usage: AFMUsageCounter
    let consentRequests = AFMLockedValue(0)
    let provider: AppleFoundationModelsProvider

    init(
        configure: (FakeAFMBackend) -> Void = { _ in },
        cloudEnabled: Bool = true,
        consentAnswer: Bool = true,
        alreadyConsented: Bool = false,
        cloudCallCeiling: Int? = nil,
        screenLanguage: ResolvedLanguage = .japanese
    ) {
        configure(backend)
        let counter = AFMUsageCounter(cloudCallCeiling: cloudCallCeiling)
        usage = counter
        let requests = consentRequests
        provider = AppleFoundationModelsProvider(
            backend: backend,
            usage: counter,
            cloudEnabled: { cloudEnabled },
            cloudConsentGranted: { alreadyConsented },
            requestCloudConsent: {
                requests.withValue { $0 += 1 }
                return consentAnswer
            },
            uiLanguage: { screenLanguage }
        )
    }

    func request(
        _ source: String,
        feature: PromptFeature,
        language: ResolvedLanguage = .japanese,
        targetQuizCount: Int = 5
    ) -> AIRequest {
        AIRequest(sourceText: source, userPrompt: "要点を残す", language: language, feature: feature, targetQuizCount: targetQuizCount)
    }
}

// MARK: - Routing

final class AFMProviderRoutingTests: XCTestCase {
    func testKindAndAvailability() async {
        let harness = Harness()
        XCTAssertEqual(harness.provider.kind, .appleFoundationModels)
        let available = await harness.provider.availability()
        XCTAssertEqual(available, .available)
    }

    func testEveryOnDeviceUnavailabilityHasAReasonInBothLanguages() async {
        for state in [AFMOnDeviceAvailability.deviceNotEligible, .appleIntelligenceNotEnabled, .modelNotReady, .unknown] {
            for language in ResolvedLanguage.allCases {
                let message = AFMMessages.onDeviceUnavailable(state, language: language)
                XCTAssertFalse(message.isEmpty)
            }
            let harness = Harness(configure: { $0.onDeviceState = state })
            guard case .unavailable(let reason) = await harness.provider.availability() else {
                return XCTFail("expected unavailable for \(state)")
            }
            XCTAssertFalse(reason.isEmpty)
        }
        XCTAssertNotEqual(
            AFMMessages.onDeviceUnavailable(.appleIntelligenceNotEnabled, language: .japanese),
            AFMMessages.onDeviceUnavailable(.modelNotReady, language: .japanese)
        )
    }

    func testSupportsLanguageReflectsTheBackend() {
        let harness = Harness(configure: { $0.onDeviceLanguages = [.english] })
        XCTAssertTrue(harness.provider.supportsLanguage(.english))
        XCTAssertFalse(harness.provider.supportsLanguage(.japanese))
    }

    func testTextThatFitsRunsOnDeviceOnly() async throws {
        let harness = Harness()
        let output = try await harness.provider.generate(harness.request(makeSource(paragraphs: 2), feature: .summary))

        XCTAssertEqual(output, "summary 1")
        XCTAssertEqual(harness.usage.snapshot, AFMUsageCounter.Snapshot(onDeviceCalls: 1, cloudCalls: 0))
        XCTAssertEqual(harness.backend.calls(on: .cloud).count, 0)
        XCTAssertEqual(harness.consentRequests.value, 0, "consent is asked only when something would leave the device")
    }

    func testOversizedTextWithCloudOnGoesToTheCloudModelOnce() async throws {
        let harness = Harness()
        let long = makeSource(paragraphs: 40, sentencesPerParagraph: 12)
        XCTAssertGreaterThan(long.count, 4_096, "larger than the on-device window")

        let output = try await harness.provider.generate(harness.request(long, feature: .summary))

        XCTAssertEqual(output, "summary 1")
        XCTAssertEqual(harness.usage.snapshot, AFMUsageCounter.Snapshot(onDeviceCalls: 0, cloudCalls: 1))
        XCTAssertEqual(harness.backend.textCalls.first?.request.target, .cloud)
        XCTAssertEqual(harness.consentRequests.value, 1)
        XCTAssertEqual(harness.backend.textCalls.first?.request.prompt, long, "the whole text goes in one cloud call")
    }

    func testOversizedSummaryWithCloudOffIsSplitOnDevice() async throws {
        let long = makeSource(paragraphs: 40, sentencesPerParagraph: 12)
        let harness = Harness(
            configure: { $0.textHandler = { request, index in "要約\(index)" } },
            cloudEnabled: false
        )

        let output = try await harness.provider.generate(harness.request(long, feature: .summary))

        let calls = harness.backend.textCalls
        XCTAssertGreaterThanOrEqual(calls.count, 3, "at least two sections plus the combining call")
        XCTAssertEqual(harness.usage.cloudCalls, 0)
        XCTAssertEqual(harness.consentRequests.value, 0)
        XCTAssertEqual(calls.allSatisfy { $0.request.target == .onDevice }, true)

        // Sections cover the source in order; the last call combines the partial summaries.
        let sectionCalls = calls.dropLast()
        for call in sectionCalls {
            XCTAssertTrue(long.contains(call.request.prompt), "each section is a verbatim piece of the source")
        }
        XCTAssertEqual(sectionCalls.map(\.request.prompt).joined().filter { !$0.isWhitespace }, long.filter { !$0.isWhitespace })
        XCTAssertTrue(calls.last?.request.prompt.contains("要約1") == true)
        XCTAssertEqual(output, "要約\(calls.count)")
    }

    func testOversizedQuizWithCloudOffUsesOriginalSectionsNotASummary() async throws {
        let long = makeSource(paragraphs: 100, sentencesPerParagraph: 12)
        let harness = Harness(
            configure: { backend in
                backend.quizHandler = { _, index in
                    // One shared question (a duplicate across sections) plus two unique per section.
                    [makeQuestion("共通の問い"), makeQuestion("問い\(index)-1"), makeQuestion("問い\(index)-2")]
                }
            },
            cloudEnabled: false
        )

        let output = try await harness.provider.generate(harness.request(long, feature: .quiz, targetQuizCount: 8))

        XCTAssertEqual(harness.backend.textCalls.count, 0, "no summary is ever generated for a quiz")
        XCTAssertGreaterThanOrEqual(harness.backend.quizCalls.count, 2)
        XCTAssertEqual(harness.usage.cloudCalls, 0)
        for call in harness.backend.quizCalls {
            XCTAssertTrue(long.contains(call.request.prompt), "quiz sections are cut from the original text")
        }

        let quiz = try Quiz.decode(output)
        XCTAssertEqual(quiz.questions.count, 8)
        XCTAssertEqual(Set(quiz.questions.map(\.question)).count, quiz.questions.count)
        XCTAssertEqual(quiz.questions.filter { $0.question == "共通の問い" }.count, 1, "the duplicate was merged")
    }

    func testQuizWithTooFewGroundedQuestionsFailsWithoutAPartialQuiz() async {
        let harness = Harness(configure: { $0.quizHandler = { _, _ in [makeQuestion("唯一の問い")] } })
        do {
            _ = try await harness.provider.generate(harness.request(makeSource(paragraphs: 2), feature: .quiz, targetQuizCount: 3))
            XCTFail("expected an error")
        } catch let AIError.other(message) {
            XCTAssertEqual(message, AFMMessages.insufficientQuestions(generated: 1, language: .japanese))
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testQuizThatFitsOnDeviceReturnsValidatedJSON() async throws {
        let harness = Harness(configure: { backend in
            backend.quizHandler = { _, _ in
                [makeQuestion("一"), makeQuestion("二"), makeQuestion("三"),
                 // Invalid candidates are dropped, not repaired.
                 QuizQuestion(question: "同じ選択肢", choices: QuizChoices(a: "x", b: "x", c: "y"), correctAnswer: .a, explanation: "e"),
                 QuizQuestion(question: "解説なし", choices: QuizChoices(a: "x", b: "y", c: "z"), correctAnswer: .b, explanation: " ")]
            }
        })
        let output = try await harness.provider.generate(harness.request(makeSource(paragraphs: 2), feature: .quiz, targetQuizCount: 5))

        let quiz = try Quiz.decode(output)
        XCTAssertEqual(quiz.questions.map(\.question), ["一", "二", "三"])
        XCTAssertEqual(harness.backend.quizCalls.first?.maximumQuestionCount, 5)
        XCTAssertEqual(harness.backend.quizCalls.count, 1)
    }

    func testOversizedQuizWithCloudOnUsesTheCloudModel() async throws {
        let long = makeSource(paragraphs: 40, sentencesPerParagraph: 12)
        let harness = Harness(configure: { $0.quizHandler = { _, _ in (1...5).map { makeQuestion("問い\($0)") } } })

        let output = try await harness.provider.generate(harness.request(long, feature: .quiz, targetQuizCount: 5))

        XCTAssertEqual(try Quiz.decode(output).questions.count, 5)
        XCTAssertEqual(harness.usage.snapshot, AFMUsageCounter.Snapshot(onDeviceCalls: 0, cloudCalls: 1))
        XCTAssertEqual(harness.backend.quizCalls.first?.request.target, .cloud)
    }

    func testDiagramWithCloudOffIsDeclinedWithoutAnyModelCall() async {
        let harness = Harness(cloudEnabled: false)
        do {
            _ = try await harness.provider.generate(harness.request(makeSource(paragraphs: 2), feature: .diagram))
            XCTFail("expected a decline")
        } catch let AIError.other(message) {
            XCTAssertEqual(message, AFMMessages.diagramDeclined(.cloudSendingOff, language: .japanese))
        } catch {
            XCTFail("unexpected \(error)")
        }
        XCTAssertTrue(harness.backend.calls.isEmpty, "a diagram never runs on-device")
        XCTAssertEqual(harness.usage.snapshot, AFMUsageCounter.Snapshot())
        XCTAssertEqual(harness.consentRequests.value, 0)
    }

    func testShortDiagramStillNeverRunsOnDevice() async {
        // Even a text that fits the on-device window is not turned into a diagram on-device.
        let harness = Harness(configure: { $0.isMacOS27OrLater = false })
        do {
            _ = try await harness.provider.generate(harness.request("短い本文。", feature: .diagram))
            XCTFail("expected a decline")
        } catch let AIError.other(message) {
            XCTAssertEqual(message, AFMMessages.diagramDeclined(.needsMacOS27, language: .japanese))
        } catch {
            XCTFail("unexpected \(error)")
        }
        XCTAssertTrue(harness.backend.calls.isEmpty)
    }

    func testDiagramWithCloudOnUsesTheCloudModelAndValidatesTheHTML() async throws {
        let harness = Harness(configure: { $0.textHandler = { _, _ in validDiagramHTML } })
        let output = try await harness.provider.generate(harness.request(makeSource(paragraphs: 2), feature: .diagram))

        XCTAssertEqual(output, validDiagramHTML)
        XCTAssertEqual(harness.usage.snapshot, AFMUsageCounter.Snapshot(onDeviceCalls: 0, cloudCalls: 1))
        XCTAssertEqual(harness.backend.textCalls.first?.request.target, .cloud)
        XCTAssertEqual(harness.consentRequests.value, 1)
    }

    func testDiagramThatFailsHTMLValidationIsRejected() async {
        let harness = Harness(configure: {
            $0.textHandler = { _, _ in "<!DOCTYPE html><html><head></head><body><script>alert(1)</script></body></html>" }
        })
        do {
            _ = try await harness.provider.generate(harness.request(makeSource(paragraphs: 2), feature: .diagram))
            XCTFail("expected an error")
        } catch let AIError.other(message) {
            XCTAssertEqual(message, AFMMessages.invalidDiagram(.activeContent, language: .japanese))
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testDiagramTooLongForTheCloudWindowIsNotSplit() async {
        let harness = Harness(configure: { $0.cloud = .available(contextSize: 2_000) })
        do {
            _ = try await harness.provider.generate(harness.request(makeSource(paragraphs: 20), feature: .diagram))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AIError, .contextExceeded)
        }
        XCTAssertTrue(harness.backend.calls.isEmpty)
    }

    func testURLsAreRemovedBeforeAnyPromptIsBuilt() async throws {
        let harness = Harness()
        _ = try await harness.provider.generate(harness.request("詳細は https://example.com/page を参照。本文です。", feature: .summary))
        let prompt = try XCTUnwrap(harness.backend.textCalls.first?.request.prompt)
        XCTAssertFalse(prompt.contains("example"))
        XCTAssertFalse(prompt.contains("http"))
    }

    func testEmptySourceFailsWithoutModelCalls() async {
        let harness = Harness()
        do {
            _ = try await harness.provider.generate(harness.request("   \n ", feature: .summary))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AIError, .other(AFMMessages.emptySource(language: .japanese)))
        }
        XCTAssertTrue(harness.backend.calls.isEmpty)
    }

    func testOnDeviceModelUnavailableFailsBeforeAnyCall() async {
        let harness = Harness(configure: { $0.onDeviceState = .appleIntelligenceNotEnabled })
        do {
            _ = try await harness.provider.generate(harness.request("本文。", feature: .summary))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AIError, .other(AFMMessages.onDeviceUnavailable(.appleIntelligenceNotEnabled, language: .japanese)))
        }
        XCTAssertTrue(harness.backend.calls.isEmpty)
    }

    func testUnsupportedLanguageIsReportedForOnDeviceAndForCloud() async {
        let onDevice = Harness(configure: { $0.onDeviceLanguages = [.english] })
        do {
            _ = try await onDevice.provider.generate(onDevice.request("本文。", feature: .summary))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AIError, .unsupportedLanguage)
        }
        XCTAssertTrue(onDevice.backend.calls.isEmpty)

        let cloud = Harness(configure: { $0.cloudLanguages = [.english] })
        do {
            _ = try await cloud.provider.generate(cloud.request(makeSource(paragraphs: 2), feature: .diagram))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AIError, .unsupportedLanguage)
        }
        XCTAssertTrue(cloud.backend.calls.isEmpty)
    }

    func testEnglishRequestsUseEnglishInstructions() async throws {
        let harness = Harness()
        _ = try await harness.provider.generate(harness.request("A short English text.", feature: .summary, language: .english))
        let instructions = try XCTUnwrap(harness.backend.textCalls.first?.request.instructions)
        XCTAssertTrue(instructions.contains("Output format"))
        XCTAssertFalse(instructions.contains("出力形式"))
    }
}

// MARK: - Cloud consent and availability

final class AFMProviderCloudGatingTests: XCTestCase {
    private let long = makeSource(paragraphs: 40, sentencesPerParagraph: 12)

    func testDeclinedConsentSendsNothingAndFallsBackToOnDeviceSplitting() async throws {
        let harness = Harness(consentAnswer: false)
        let output = try await harness.provider.generate(harness.request(long, feature: .summary))

        XCTAssertFalse(output.isEmpty)
        XCTAssertEqual(harness.consentRequests.value, 1)
        XCTAssertEqual(harness.usage.cloudCalls, 0, "a declined consent never reaches the cloud")
        XCTAssertEqual(harness.backend.calls(on: .cloud).count, 0)
        XCTAssertGreaterThanOrEqual(harness.backend.calls(on: .onDevice).count, 3)
    }

    func testDeclinedConsentDeclinesTheDiagramWithTheConsentReason() async {
        let harness = Harness(consentAnswer: false)
        do {
            _ = try await harness.provider.generate(harness.request(makeSource(paragraphs: 2), feature: .diagram))
            XCTFail("expected a decline")
        } catch {
            XCTAssertEqual(error as? AIError, .other(AFMMessages.diagramDeclined(.consentDeclined, language: .japanese)))
        }
        XCTAssertTrue(harness.backend.calls.isEmpty)
        XCTAssertEqual(harness.usage.snapshot, AFMUsageCounter.Snapshot())
    }

    func testConsentIsAskedOncePerSessionOnceGranted() async throws {
        let harness = Harness(configure: { $0.quizHandler = { _, _ in (1...5).map { makeQuestion("問い\($0)") } } })
        _ = try await harness.provider.generate(harness.request(long, feature: .summary))
        _ = try await harness.provider.generate(harness.request(long, feature: .quiz))
        XCTAssertEqual(harness.consentRequests.value, 1)
        XCTAssertEqual(harness.usage.cloudCalls, 2)
    }

    func testStoredConsentIsNeverAskedAgain() async throws {
        let harness = Harness(alreadyConsented: true)
        _ = try await harness.provider.generate(harness.request(long, feature: .summary))
        XCTAssertEqual(harness.consentRequests.value, 0)
        XCTAssertEqual(harness.usage.cloudCalls, 1)
    }

    func testConsentIsNotAskedWhenSendingIsOff() async throws {
        let harness = Harness(cloudEnabled: false)
        _ = try await harness.provider.generate(harness.request(long, feature: .summary))
        XCTAssertEqual(harness.consentRequests.value, 0)
        XCTAssertEqual(harness.usage.cloudCalls, 0)
    }

    func testMacOS26BehavesLikeCloudOff() async throws {
        let harness = Harness(configure: { $0.isMacOS27OrLater = false })
        let output = try await harness.provider.generate(harness.request(long, feature: .summary))
        XCTAssertFalse(output.isEmpty)
        XCTAssertEqual(harness.consentRequests.value, 0)
        XCTAssertEqual(harness.usage.cloudCalls, 0)
        XCTAssertGreaterThanOrEqual(harness.backend.calls(on: .onDevice).count, 3)
    }

    func testUnavailableCloudModelFallsBackForSummaryWithoutAskingConsent() async throws {
        let harness = Harness(configure: { $0.cloud = .unavailable(reason: "system not ready") })
        _ = try await harness.provider.generate(harness.request(long, feature: .summary))
        XCTAssertEqual(harness.consentRequests.value, 0)
        XCTAssertEqual(harness.usage.cloudCalls, 0)
    }

    func testQuotaReachedFallsBackForSummaryButTheDiagramReportsTheResetTime() async throws {
        let reset = Date(timeIntervalSince1970: 1_800_000_000)
        let harness = Harness(configure: { $0.cloud = .quotaReached(resetAt: reset) })

        let summary = try await harness.provider.generate(harness.request(long, feature: .summary))
        XCTAssertFalse(summary.isEmpty)
        XCTAssertEqual(harness.usage.cloudCalls, 0)

        do {
            _ = try await harness.provider.generate(harness.request("本文。", feature: .diagram))
            XCTFail("expected rate limit")
        } catch {
            XCTAssertEqual(error as? AIError, .rateLimited(resetAt: reset))
        }
    }

    func testCloudCallCeilingStopsTheCallBeforeAnythingIsSent() async {
        let harness = Harness(cloudCallCeiling: 0)
        do {
            _ = try await harness.provider.generate(harness.request(long, feature: .summary))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AIError, .other(AFMMessages.cloudCallCeiling(language: .japanese)))
        }
        XCTAssertTrue(harness.backend.calls.isEmpty, "the ceiling is checked before the backend is called")
        XCTAssertEqual(harness.usage.cloudCalls, 0)
    }

    func testUsageCounterCountsExactlyAndEnforcesItsCeiling() {
        let counter = AFMUsageCounter(cloudCallCeiling: 2)
        XCTAssertTrue(counter.reserve(.onDevice))
        XCTAssertTrue(counter.reserve(.cloud))
        XCTAssertTrue(counter.reserve(.cloud))
        XCTAssertFalse(counter.reserve(.cloud))
        XCTAssertTrue(counter.reserve(.onDevice))
        XCTAssertEqual(counter.snapshot, AFMUsageCounter.Snapshot(onDeviceCalls: 2, cloudCalls: 2))
        counter.reset()
        XCTAssertEqual(counter.snapshot, AFMUsageCounter.Snapshot())
    }

    func testUsageCounterIsThreadSafe() async {
        let counter = AFMUsageCounter()
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<200 {
                group.addTask { _ = counter.reserve(index.isMultiple(of: 2) ? .cloud : .onDevice) }
            }
        }
        XCTAssertEqual(counter.snapshot, AFMUsageCounter.Snapshot(onDeviceCalls: 100, cloudCalls: 100))
    }

    func testAdHocBinaryHasNoPrivateCloudComputeEntitlementAndLiveBackendReportsMissingEntitlement() async {
        XCTAssertFalse(LiveAFMBackend.hasPrivateCloudComputeEntitlement())
        let status = await LiveAFMBackend(hasCloudEntitlement: { false }).cloudStatus()
        if #available(macOS 27.0, *) {
            XCTAssertEqual(status, .missingEntitlement)
        } else {
            XCTAssertEqual(status, .unavailable(reason: "macOS 27 or later is required"))
        }
    }

    func testMissingCloudEntitlementFallsBackOnDeviceAndDeclinesDiagramWithoutAskingConsent() async throws {
        let harness = Harness(configure: {
            $0.cloud = .missingEntitlement
            $0.quizHandler = { request, _ in
                XCTAssertEqual(request.target, .onDevice)
                return (1...4).map { makeQuestion("質問\($0)") }
            }
        })

        let summary = try await harness.provider.generate(harness.request(long, feature: .summary))
        XCTAssertFalse(summary.isEmpty)

        let quiz = try await harness.provider.generate(harness.request(long, feature: .quiz))
        XCTAssertFalse(quiz.isEmpty)

        XCTAssertEqual(harness.consentRequests.value, 0)
        XCTAssertEqual(harness.usage.cloudCalls, 0)
        XCTAssertGreaterThan(harness.usage.onDeviceCalls, 0)

        for language in [ResolvedLanguage.japanese, .english] {
            let diagram = Harness(configure: { $0.cloud = .missingEntitlement }, screenLanguage: language)
            let content: ResolvedLanguage = language == .english ? .japanese : .english
            do {
                _ = try await diagram.provider.generate(diagram.request("本文。", feature: .diagram, language: content))
                XCTFail("expected diagram decline")
            } catch {
                XCTAssertEqual(error as? AIError, .other(AFMMessages.diagramDeclined(.missingCloudEntitlement, language: language)))
            }
            XCTAssertEqual(diagram.consentRequests.value, 0)
            XCTAssertEqual(diagram.usage.cloudCalls, 0)
        }
        XCTAssertEqual(harness.consentRequests.value, 0)
        XCTAssertEqual(harness.usage.cloudCalls, 0)
    }
}

// MARK: - Context window handling

final class AFMProviderContextTests: XCTestCase {
    func testCloudContextSizeExceededSplitsAndRetriesTheSections() async throws {
        let long = makeSource(paragraphs: 40, sentencesPerParagraph: 12)
        let harness = Harness(configure: { backend in
            backend.textHandler = { request, index in
                // The first cloud call (the whole text) is rejected; sections and the merge succeed.
                if index == 1 { throw AIError.contextExceeded }
                return "部分要約\(index)"
            }
        })

        let output = try await harness.provider.generate(harness.request(long, feature: .summary))

        let calls = harness.backend.textCalls
        XCTAssertEqual(calls.first?.request.prompt, long)
        XCTAssertGreaterThanOrEqual(calls.count, 4, "rejected call, at least two sections, one combine")
        XCTAssertTrue(calls.allSatisfy { $0.request.target == .cloud })
        XCTAssertEqual(harness.usage.cloudCalls, calls.count)
        XCTAssertEqual(output, "部分要約\(calls.count)")
        for call in calls.dropFirst().dropLast() {
            XCTAssertLessThan(call.request.prompt.count, long.count)
            XCTAssertTrue(long.contains(call.request.prompt))
        }
    }

    @available(macOS 27.0, *)
    func testRealLanguageModelContextSizeExceededErrorIsRecoveredByTheSameSplit() async throws {
        let long = makeSource(paragraphs: 40, sentencesPerParagraph: 12)
        let harness = Harness(configure: { backend in
            backend.textHandler = { _, index in
                if index == 1 {
                    throw LanguageModelError.contextSizeExceeded(.init(contextSize: 32_768, tokenCount: 40_000, debugDescription: "test"))
                }
                return "部分要約\(index)"
            }
        })
        let output = try await harness.provider.generate(harness.request(long, feature: .summary))
        XCTAssertFalse(output.isEmpty)
        XCTAssertGreaterThanOrEqual(harness.backend.textCalls.count, 4)
    }

    func testCloudQuizContextSizeExceededSplitsIntoSectionsOfTheOriginalText() async throws {
        let long = makeSource(paragraphs: 40, sentencesPerParagraph: 12)
        let harness = Harness(configure: { backend in
            backend.quizHandler = { _, index in
                if index == 1 { throw AIError.contextExceeded }
                return (1...3).map { makeQuestion("問い\(index)-\($0)") }
            }
        })

        let output = try await harness.provider.generate(harness.request(long, feature: .quiz, targetQuizCount: 5))

        XCTAssertEqual(try Quiz.decode(output).questions.count, 5)
        let calls = harness.backend.quizCalls
        XCTAssertEqual(calls.first?.request.prompt, long)
        XCTAssertGreaterThanOrEqual(calls.count, 3)
        XCTAssertTrue(calls.allSatisfy { $0.request.target == .cloud })
        for call in calls.dropFirst() { XCTAssertTrue(long.contains(call.request.prompt)) }
    }

    func testSectionsThatNeverFitFailWithContextExceededInsteadOfLooping() async {
        let long = makeSource(paragraphs: 40, sentencesPerParagraph: 12)
        let harness = Harness(configure: { $0.textHandler = { _, _ in throw AIError.contextExceeded } })

        do {
            _ = try await harness.provider.generate(harness.request(long, feature: .summary))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AIError, .contextExceeded)
        }
        XCTAssertLessThan(harness.backend.calls.count, 40, "splitting is bounded")
    }

    func testPartialSummariesThatDoNotFitTogetherAreMergedInBatches() async throws {
        let long = makeSource(paragraphs: 60, sentencesPerParagraph: 12)
        let harness = Harness(
            configure: { backend in
                backend.textHandler = { request, index in
                    // Long partial summaries force the combine step to batch.
                    String(repeating: "要", count: 1_500) + "\(index)"
                }
            },
            cloudEnabled: false
        )

        let output = try await harness.provider.generate(harness.request(long, feature: .summary))

        XCTAssertFalse(output.isEmpty)
        let window = 4_096
        for call in harness.backend.textCalls {
            XCTAssertLessThanOrEqual(call.request.instructions.count + call.request.prompt.count, window)
        }
        XCTAssertLessThan(harness.backend.textCalls.count, 100)
    }

    func testSummaryThatCannotBeMergedFailsWithContextExceeded() async {
        let long = makeSource(paragraphs: 40, sentencesPerParagraph: 12)
        let harness = Harness(
            configure: { backend in
                // Each partial summary alone nearly fills the window, so no two can ever be merged.
                backend.textHandler = { _, index in String(repeating: "要", count: 3_000) + "\(index)" }
            },
            cloudEnabled: false
        )
        do {
            _ = try await harness.provider.generate(harness.request(long, feature: .summary))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AIError, .contextExceeded)
        }
    }

    func testTokenCounterRefusingATextFallsBackToAConservativeEstimateAndStillWorks() async throws {
        let long = makeSource(paragraphs: 40, sentencesPerParagraph: 12)
        let harness = Harness(
            configure: { backend in
                // The counter refuses every text; the estimate (one token per non-ASCII character) takes over.
                backend.tokenCountError = AIError.contextExceeded
            },
            cloudEnabled: false
        )
        let output = try await harness.provider.generate(harness.request(long, feature: .summary))

        XCTAssertFalse(output.isEmpty)
        XCTAssertGreaterThanOrEqual(harness.backend.textCalls.count, 3, "the text was still split into sections")
        XCTAssertGreaterThan(harness.backend.tokenCountCalls, 0)
    }

    func testOtherTokenCountErrorsAreSurfacedNotSwallowed() async {
        let harness = Harness(configure: { $0.tokenCountError = AIError.networkOrTimeout })
        do {
            _ = try await harness.provider.generate(harness.request("本文。", feature: .summary))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AIError, .networkOrTimeout)
        }
        XCTAssertTrue(harness.backend.calls.isEmpty)
    }
}

// MARK: - Cancellation

final class AFMProviderCancellationTests: XCTestCase {
    func testCancellingDuringChunkedSummaryStopsBeforeTheNextChunk() async {
        let long = makeSource(paragraphs: 40, sentencesPerParagraph: 12)
        let harness = Harness(
            configure: { backend in
                backend.textHandler = { _, index in
                    // The first section finishes, and then the caller cancels (Esc).
                    withUnsafeCurrentTask { $0?.cancel() }
                    return "要約\(index)"
                }
            },
            cloudEnabled: false
        )
        let task = Task { try await harness.provider.generate(harness.request(long, feature: .summary)) }

        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError, "got \(error)")
        }
        XCTAssertEqual(harness.backend.calls.count, 1, "no chunk is processed after cancellation")
    }

    func testCancellingDuringChunkedQuizStopsBeforeTheNextChunk() async {
        let long = makeSource(paragraphs: 40, sentencesPerParagraph: 12)
        let harness = Harness(
            configure: { backend in
                backend.quizHandler = { _, _ in
                    withUnsafeCurrentTask { $0?.cancel() }
                    return [makeQuestion("問い")]
                }
            },
            cloudEnabled: false
        )
        let task = Task { try await harness.provider.generate(harness.request(long, feature: .quiz)) }
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError, "got \(error)")
        }
        XCTAssertEqual(harness.backend.calls.count, 1)
    }

    func testAlreadyCancelledTaskMakesNoCall() async {
        let harness = Harness()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await harness.provider.generate(harness.request("本文。", feature: .summary))
        }
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertTrue(harness.backend.calls.isEmpty)
    }

    func testCancellationSurfacingAsANetworkErrorIsStillCancellation() async {
        let harness = Harness(configure: { backend in
            backend.textHandler = { _, _ in
                withUnsafeCurrentTask { $0?.cancel() }
                throw URLError(.timedOut)
            }
        })
        let task = Task { try await harness.provider.generate(harness.request("本文。", feature: .summary)) }
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError, "got \(error)")
        }
    }

    func testCancellationErrorFromTheBackendPropagatesUnchanged() async {
        let harness = Harness(configure: { $0.textHandler = { _, _ in throw CancellationError() } })
        do {
            _ = try await harness.provider.generate(harness.request("本文。", feature: .summary))
            XCTFail("expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testCancellingWhileWaitingForConsentSendsNothing() async {
        let backend = FakeAFMBackend()
        let usage = AFMUsageCounter()
        let provider = AppleFoundationModelsProvider(
            backend: backend,
            usage: usage,
            cloudEnabled: { true },
            requestCloudConsent: {
                withUnsafeCurrentTask { $0?.cancel() }
                return true
            },
            uiLanguage: { .japanese }
        )
        let long = makeSource(paragraphs: 40, sentencesPerParagraph: 12)
        let task = Task {
            try await provider.generate(AIRequest(sourceText: long, userPrompt: "要点", language: .japanese, feature: .summary, targetQuizCount: 5))
        }
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertTrue(backend.calls.isEmpty)
        XCTAssertEqual(usage.snapshot, AFMUsageCounter.Snapshot())
    }
}

// MARK: - Error mapping

final class AFMErrorMappingTests: XCTestCase {
    private func mapped(_ error: Error, target: AFMModelTarget = .onDevice) -> AIError? {
        AFMErrorMapper.map(error, target: target) as? AIError
    }

    private let context = LanguageModelSession.GenerationError.Context(debugDescription: "test")

    func testEveryGenerationErrorCaseIsMapped() {
        typealias GenerationError = LanguageModelSession.GenerationError
        let refusal = GenerationError.Refusal(transcriptEntries: [])
        let cases: [(GenerationError, AIError)] = [
            (.exceededContextWindowSize(context), .contextExceeded),
            (.guardrailViolation(context), .contentRestricted),
            (.refusal(refusal, context), .contentRestricted),
            (.unsupportedLanguageOrLocale(context), .unsupportedLanguage),
            (.rateLimited(context), .rateLimited(resetAt: nil)),
            (.assetsUnavailable(context), .other("The on-device model assets are unavailable.")),
            (.unsupportedGuide(context), .other("The structured output guide is not supported.")),
            (.decodingFailure(context), .other("The model output could not be decoded.")),
            (.concurrentRequests(context), .other("The model is already handling a request.")),
        ]
        for (error, expected) in cases {
            XCTAssertEqual(mapped(error), expected, "\(error)")
        }
    }

    @available(macOS 27.0, *)
    func testEveryLanguageModelErrorCaseIsMapped() {
        let reset = Date(timeIntervalSince1970: 1_900_000_000)
        let cases: [(LanguageModelError, AIError)] = [
            (.contextSizeExceeded(.init(contextSize: 1, tokenCount: 2, debugDescription: "t")), .contextExceeded),
            (.rateLimited(.init(resetDate: reset, debugDescription: "t")), .rateLimited(resetAt: reset)),
            (.rateLimited(.init(resetDate: nil, debugDescription: "t")), .rateLimited(resetAt: nil)),
            (.guardrailViolation(.init(debugDescription: "t")), .contentRestricted),
            (.refusal(.init(explanation: "e", debugDescription: "t")), .contentRestricted),
            (.unsupportedTranscriptContent(.init(unsupportedContent: [], debugDescription: "t")), .other("The model does not support the transcript content.")),
            (.unsupportedGenerationGuide(.init(schemaName: nil, debugDescription: "t")), .other("The structured output guide is not supported.")),
            (.unsupportedLanguageOrLocale(.init(languageCode: .japanese, debugDescription: "t")), .unsupportedLanguage),
            (.timeout(.init(debugDescription: "t")), .networkOrTimeout),
        ]
        for (error, expected) in cases {
            XCTAssertEqual(mapped(error, target: .cloud), expected, "\(error)")
        }
    }

    @available(macOS 27.0, *)
    func testCloudModelErrorsAreMapped() {
        let reset = Date(timeIntervalSince1970: 1_900_000_000)
        typealias CloudError = PrivateCloudComputeLanguageModel.Error
        XCTAssertEqual(mapped(CloudError.networkFailure(.init(debugDescription: "t")), target: .cloud), .networkOrTimeout)
        XCTAssertEqual(mapped(CloudError.serviceUnavailable(.init(debugDescription: "t")), target: .cloud), .networkOrTimeout)
        XCTAssertEqual(
            mapped(CloudError.quotaLimitReached(.init(resetDate: reset, debugDescription: "t")), target: .cloud),
            .rateLimited(resetAt: reset)
        )
        XCTAssertEqual(mapped(SystemLanguageModel.Error.assetsUnavailable(.init(debugDescription: "t"))), .other("The on-device model assets are unavailable."))
        XCTAssertEqual(mapped(LanguageModelSession.Error.concurrentRequests), .other("The model is already handling a request."))
    }

    @available(macOS 27.0, *)
    func testRateLimitWithoutADateReadsTheQuotaResetOnlyForTheCloudModel() {
        let fallback = Date(timeIntervalSince1970: 1_950_000_000)
        let limited = LanguageModelError.rateLimited(.init(resetDate: nil, debugDescription: "t"))

        XCTAssertEqual(
            AFMErrorMapper.map(limited, target: .cloud, cloudResetDate: { fallback }) as? AIError,
            .rateLimited(resetAt: fallback)
        )
        XCTAssertEqual(
            AFMErrorMapper.map(limited, target: .onDevice, cloudResetDate: { fallback }) as? AIError,
            .rateLimited(resetAt: nil)
        )
        let quota = PrivateCloudComputeLanguageModel.Error.quotaLimitReached(.init(resetDate: nil, debugDescription: "t"))
        XCTAssertEqual(
            AFMErrorMapper.map(quota, target: .cloud, cloudResetDate: { fallback }) as? AIError,
            .rateLimited(resetAt: fallback)
        )
    }

    func testNetworkAndUnknownErrors() {
        XCTAssertEqual(mapped(URLError(.timedOut)), .networkOrTimeout)
        XCTAssertEqual(mapped(URLError(.notConnectedToInternet)), .networkOrTimeout)
        XCTAssertTrue(AFMErrorMapper.map(URLError(.cancelled), target: .cloud) is CancellationError)
        XCTAssertTrue(AFMErrorMapper.map(CancellationError(), target: .cloud) is CancellationError)
        XCTAssertEqual(mapped(AIError.contentRestricted), .contentRestricted)

        struct Unknown: Error {}
        guard case .other(let message)? = mapped(Unknown()) else { return XCTFail("expected .other") }
        XCTAssertTrue(message.contains("Unknown"))
    }

    func testProviderSurfacesMappedErrorsFromTheBackend() async {
        let cases: [(Error, AIError)] = [
            (LanguageModelSession.GenerationError.guardrailViolation(context), .contentRestricted),
            (LanguageModelSession.GenerationError.unsupportedLanguageOrLocale(context), .unsupportedLanguage),
            (URLError(.timedOut), .networkOrTimeout),
        ]
        for (backendError, expected) in cases {
            let harness = Harness(configure: { $0.textHandler = { _, _ in throw backendError } })
            do {
                _ = try await harness.provider.generate(harness.request("本文。", feature: .summary))
                XCTFail("expected an error")
            } catch {
                XCTAssertEqual(error as? AIError, expected)
            }
        }
    }

    func testRateLimitedFromTheCloudIsNotRetriedOrSwitchedSilently() async {
        let reset = Date(timeIntervalSince1970: 1_900_000_000)
        let long = makeSource(paragraphs: 40, sentencesPerParagraph: 12)
        let harness = Harness(configure: { $0.textHandler = { _, _ in throw AIError.rateLimited(resetAt: reset) } })
        do {
            _ = try await harness.provider.generate(harness.request(long, feature: .summary))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AIError, .rateLimited(resetAt: reset))
        }
        XCTAssertEqual(harness.backend.calls.count, 1)
    }
}

// MARK: - Quiz output types

final class AFMQuizGenerableTests: XCTestCase {
    func testGeneratedQuestionConvertsToAQuizQuestion() throws {
        let output = AFMQuizQuestionOutput(
            question: "問い",
            choiceA: "あ",
            choiceB: "い",
            choiceC: "う",
            correctAnswer: " B ",
            explanation: "解説"
        )
        let question = try XCTUnwrap(output.quizQuestion)
        XCTAssertEqual(question.correctAnswer, .b)
        XCTAssertEqual(question.choices, QuizChoices(a: "あ", b: "い", c: "う"))
    }

    func testUnknownAnswerLetterIsRejected() {
        let output = AFMQuizQuestionOutput(question: "問い", choiceA: "あ", choiceB: "い", choiceC: "う", correctAnswer: "d", explanation: "解説")
        XCTAssertNil(output.quizQuestion)
    }

    func testCandidateQuestionsAreCappedAndSkipUnconvertibleOnes() {
        let good = (1...4).map {
            AFMQuizQuestionOutput(question: "問い\($0)", choiceA: "あ\($0)", choiceB: "い\($0)", choiceC: "う\($0)", correctAnswer: "c", explanation: "解説")
        }
        let bad = AFMQuizQuestionOutput(question: "不正", choiceA: "あ", choiceB: "い", choiceC: "う", correctAnswer: "z", explanation: "解説")
        let output = AFMQuizOutput(questions: [bad] + good)
        XCTAssertEqual(output.candidateQuestions(limit: 3).map(\.question), ["問い1", "問い2", "問い3"])
    }

    func testGeneratedSchemaIsAvailable() {
        // The macro-generated schema exists on the deployment target (macOS 26.4), without any #available guard.
        _ = AFMQuizOutput.generationSchema
    }

    func testValidationDropsQuestionsBreakingTheQuizRulesAndFinalJSONRoundTrips() throws {
        let valid = makeQuestion("正しい問い")
        let duplicateChoices = QuizQuestion(question: "重複", choices: QuizChoices(a: "x", b: "x", c: "z"), correctAnswer: .a, explanation: "e")
        let emptyQuestion = QuizQuestion(question: "  ", choices: QuizChoices(a: "x", b: "y", c: "z"), correctAnswer: .a, explanation: "e")
        XCTAssertEqual(AFMQuizValidation.validQuestions([duplicateChoices, valid, emptyQuestion]), [valid])

        let json = try AFMQuizValidation.validatedJSON(for: [valid, makeQuestion("別の問い")])
        XCTAssertEqual(try Quiz.decode(json).questions.count, 2)
        XCTAssertThrowsError(try AFMQuizValidation.validatedJSON(for: [valid, valid]), "duplicates fail the shared Quiz rules")
    }

    func testQuestionsPerSectionAsksAlittleMoreThanAnEvenShareWithinBounds() {
        let pipeline = AFMPipeline(
            backend: FakeAFMBackend(),
            usage: AFMUsageCounter(),
            configuration: AFMConfiguration(),
            request: AIRequest(sourceText: "", userPrompt: "", language: .japanese, feature: .quiz, targetQuizCount: 8),
            tokensPerCharacter: 1
        )
        XCTAssertEqual(pipeline.questionsPerSection(total: 8, sections: 4), 3)
        XCTAssertEqual(pipeline.questionsPerSection(total: 10, sections: 1), 4, "capped")
        XCTAssertEqual(pipeline.questionsPerSection(total: 3, sections: 10), 2, "at least two")
    }
}

// MARK: - Benchmark corpus

struct AFMBenchmarkEntry: Codable, Equatable {
    let id: String
    let language: String
    let lengthBucket: String
    let title: String
    let text: String
}

private final class AFMTestBundleToken {}

enum AFMBenchmarkCorpus {
    static let fileName = "afm-benchmark-corpus"

    static func load() throws -> [AFMBenchmarkEntry] {
        let data = try Data(contentsOf: url())
        return try JSONDecoder().decode([AFMBenchmarkEntry].self, from: data)
    }

    private static func url() throws -> URL {
        let bundle = Bundle(for: AFMTestBundleToken.self)
        if let found = bundle.url(forResource: fileName, withExtension: "json")
            ?? bundle.url(forResource: fileName, withExtension: "json", subdirectory: "Fixtures") {
            return found
        }
        // Falls back to the source tree when the fixture was not copied into the bundle.
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/\(fileName).json")
        guard FileManager.default.fileExists(atPath: source.path) else { throw CocoaError(.fileNoSuchFile) }
        return source
    }
}

final class AFMBenchmarkCorpusTests: XCTestCase {
    func testCorpusHasTwelveEntriesWithTheRequiredLanguageAndLengthMix() throws {
        let corpus = try AFMBenchmarkCorpus.load()
        XCTAssertEqual(corpus.count, 12)
        XCTAssertEqual(Set(corpus.map(\.id)).count, 12, "ids are unique")

        let japanese = corpus.filter { $0.language == "ja" }
        let english = corpus.filter { $0.language == "en" }
        XCTAssertEqual(japanese.count, 9)
        XCTAssertEqual(english.count, 3)
        for bucket in ["short", "medium", "long"] {
            XCTAssertEqual(japanese.filter { $0.lengthBucket == bucket }.count, 3, "ja \(bucket)")
            XCTAssertEqual(english.filter { $0.lengthBucket == bucket }.count, 1, "en \(bucket)")
        }
    }

    func testEntryLengthsStayInsideTheirBuckets() throws {
        let ranges: [String: ClosedRange<Int>] = [
            "ja-short": 350...650, "ja-medium": 1_500...2_400, "ja-long": 5_000...7_500,
            "en-short": 380...600, "en-medium": 1_500...2_300, "en-long": 4_800...6_500,
        ]
        for entry in try AFMBenchmarkCorpus.load() {
            let key = "\(entry.language)-\(entry.lengthBucket)"
            let range = try XCTUnwrap(ranges[key], key)
            XCTAssertTrue(range.contains(entry.text.count), "\(entry.id) has \(entry.text.count) characters, expected \(range)")
            XCTAssertFalse(entry.title.isEmpty)
        }
    }

    func testCorpusContainsNoURLsEmailsOrLocalPaths() throws {
        for entry in try AFMBenchmarkCorpus.load() {
            let text = entry.title + "\n" + entry.text
            XCTAssertEqual(TextCleaner.removingURLs(from: text), text.trimmingCharacters(in: .whitespacesAndNewlines), "\(entry.id) has a URL or domain")
            XCTAssertNil(text.range(of: AFMPrivacyPatterns.emailPattern, options: .regularExpression), "\(entry.id) has an email-like string")
            XCTAssertNil(text.range(of: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+"#, options: .regularExpression), "\(entry.id) has an at-sign address")
            XCTAssertFalse(AFMPrivacyPatterns.containsLocalPath(text), entry.id)
            XCTAssertFalse(text.contains("://"), entry.id)
        }
    }

    func testEnglishEntriesAreEnglishAndJapaneseEntriesAreJapanese() throws {
        for entry in try AFMBenchmarkCorpus.load() {
            let japaneseCharacters = entry.text.unicodeScalars.filter { (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) }.count
            let share = Double(japaneseCharacters) / Double(entry.text.unicodeScalars.count)
            if entry.language == "ja" {
                XCTAssertGreaterThan(share, 0.5, entry.id)
            } else {
                XCTAssertLessThan(share, 0.01, entry.id)
            }
        }
    }

    func testReportRedactionRemovesURLsEmailsAndLocalPaths() {
        let probe = "see " + "https://" + "example.org/x" + " or mail " + "a.b" + "@" + "example.org" + " in " + AFMPrivacyPatterns.localPathPrefixes[0] + "name/file"
        let redacted = AFMPrivacyPatterns.redact(probe)
        XCTAssertFalse(redacted.contains("example"))
        XCTAssertFalse(redacted.contains("@"))
        XCTAssertFalse(AFMPrivacyPatterns.containsLocalPath(redacted))
        XCTAssertTrue(redacted.contains("[redacted]"))
    }

    func testQuizTargetsSpanTheSpecRules() throws {
        let targets = Set(try AFMBenchmarkCorpus.load().map { QuizQuestionCount.target(for: $0.text) })
        XCTAssertTrue(targets.contains(3) && targets.contains(5) && targets.contains(8), "targets \(targets)")
    }
}

// MARK: - Opt-in live benchmark

/// Measures Apple Foundation Models quality on the benchmark corpus with REAL model calls.
///
/// It does nothing unless `RSVP_RUN_AFM_BENCHMARK=1` (run it through `scripts/run-afm-benchmark.sh`, which sets
/// the `TEST_RUNNER_` prefixed variables Xcode forwards to the test process). Cloud model calls are capped by a
/// hard ceiling inside `AFMUsageCounter`; the cloud model needs macOS 27 and the user's consent, which the
/// benchmark harness grants for this corpus only (original, non-sensitive texts).
///
/// The report holds only aggregate counts, pass rates, lengths, call counts and short redacted excerpts.
final class AFMLiveBenchmarkTests: XCTestCase {
    /// Workstream ceiling is 50 cloud calls in total; this run stops at 38 to leave room for reruns.
    static let cloudCallCeiling = 38
    static let passRateThreshold = 0.8
    static let diagramThreshold = 2.0 / 3.0

    private enum Path: String, Codable { case cloudOff, cloudOn }

    private struct ItemResult: Codable {
        var id: String
        var language: String
        var lengthBucket: String
        var sourceCharacters: Int
        var feature: String
        var path: Path
        var outcome: String // pass | fail | skippedCloudCeiling | skippedNoEntitlement
        var failure: String?
        var outputCharacters: Int
        var onDeviceCalls: Int
        var cloudCalls: Int
        var seconds: Double
        var excerpt: String?
    }

    private struct Aggregate: Codable {
        var feature: String
        var path: Path
        var attempted: Int
        var passed: Int
        var skippedCloudCeiling: Int
        var skippedNoEntitlement: Int
        var passRate: Double
        var threshold: Double
        var meetsThreshold: Bool
        var failures: [String: Int]
        var averageOutputCharacters: Int
        var averageSeconds: Double
    }

    private struct Report: Codable {
        var schemaVersion = 1
        var corpus: [String: Int]
        var cloudEntitled: Bool
        var cloudCallCeiling: Int
        var onDeviceCalls: Int
        var cloudCalls: Int
        var cloudConsent = "granted by the benchmark harness for the original, non-sensitive corpus"
        var aggregates: [Aggregate]
        var items: [ItemResult]
    }

    func testLiveBenchmark() async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipIf(environment["RSVP_RUN_AFM_BENCHMARK"] != "1", "Set RSVP_RUN_AFM_BENCHMARK=1 (scripts/run-afm-benchmark.sh) to run the live Apple Foundation Models benchmark.")

        let corpus = try AFMBenchmarkCorpus.load()
        XCTAssertEqual(corpus.count, 12)

        let cloudEntitled = LiveAFMBackend.hasPrivateCloudComputeEntitlement()
        let usage = AFMUsageCounter(cloudCallCeiling: Self.cloudCallCeiling)
        let cloudOn = AFMLockedValue(false)
        let provider = AppleFoundationModelsProvider(
            backend: LiveAFMBackend(),
            usage: usage,
            cloudEnabled: { cloudOn.value },
            requestCloudConsent: { true },
            uiLanguage: { .japanese }
        )
        guard case .available = await provider.availability() else {
            return XCTFail("The on-device model is unavailable; the benchmark cannot run.")
        }

        let chunker = try BudouXChunker()
        var items: [ItemResult] = []

        // Order keeps the cloud-free measurements first and the diagrams (one cloud call each) last.
        for entry in corpus { items.append(await run(entry, feature: .summary, path: .cloudOff, cloud: false, cloudEntitled: cloudEntitled, provider, usage, cloudOn, chunker)) }
        for entry in corpus { items.append(await run(entry, feature: .quiz, path: .cloudOff, cloud: false, cloudEntitled: cloudEntitled, provider, usage, cloudOn, chunker)) }
        for entry in corpus { items.append(await run(entry, feature: .summary, path: .cloudOn, cloud: true, cloudEntitled: cloudEntitled, provider, usage, cloudOn, chunker)) }
        for entry in corpus { items.append(await run(entry, feature: .quiz, path: .cloudOn, cloud: true, cloudEntitled: cloudEntitled, provider, usage, cloudOn, chunker)) }
        for entry in corpus { items.append(await run(entry, feature: .diagram, path: .cloudOn, cloud: true, cloudEntitled: cloudEntitled, provider, usage, cloudOn, chunker)) }

        let aggregates = Self.aggregate(items)
        let report = Report(
            corpus: ["total": corpus.count, "ja": corpus.filter { $0.language == "ja" }.count, "en": corpus.filter { $0.language == "en" }.count],
            cloudEntitled: cloudEntitled,
            cloudCallCeiling: Self.cloudCallCeiling,
            onDeviceCalls: usage.onDeviceCalls,
            cloudCalls: usage.cloudCalls,
            aggregates: aggregates,
            items: items
        )
        try Self.emit(report, environment: environment)

        XCTAssertLessThanOrEqual(usage.cloudCalls, Self.cloudCallCeiling)
        if environment["RSVP_AFM_BENCHMARK_ENFORCE"] == "1" {
            for aggregate in aggregates where aggregate.skippedNoEntitlement == 0 {
                XCTAssertTrue(aggregate.meetsThreshold, "\(aggregate.feature)/\(aggregate.path.rawValue): \(aggregate.passed)/\(aggregate.attempted)")
            }
        }
    }

    // MARK: Running one item

    private func run(
        _ entry: AFMBenchmarkEntry,
        feature: PromptFeature,
        path: Path,
        cloud: Bool,
        cloudEntitled: Bool,
        _ provider: AppleFoundationModelsProvider,
        _ usage: AFMUsageCounter,
        _ cloudOn: AFMLockedValue<Bool>,
        _ chunker: BudouXChunker
    ) async -> ItemResult {
        let language: ResolvedLanguage = entry.language == "en" ? .english : .japanese
        var result = ItemResult(
            id: entry.id, language: entry.language, lengthBucket: entry.lengthBucket, sourceCharacters: entry.text.count,
            feature: feature.rawValue, path: path, outcome: "fail", failure: nil, outputCharacters: 0,
            onDeviceCalls: 0, cloudCalls: 0, seconds: 0, excerpt: nil
        )

        if cloud, !cloudEntitled {
            result.outcome = "skippedNoEntitlement"
            return result
        }

        cloudOn.withValue { $0 = cloud }
        let before = usage.snapshot
        if cloud, usage.cloudCalls >= Self.cloudCallCeiling {
            result.outcome = "skippedCloudCeiling"
            return result
        }

        let target = QuizQuestionCount.target(for: entry.text)
        let request = AIRequest(
            sourceText: entry.text,
            userPrompt: PromptStore.defaultContent(for: feature, language: language),
            language: language,
            feature: feature,
            targetQuizCount: target
        )
        let started = Date()
        do {
            let output = try await provider.generate(request)
            result.outputCharacters = output.count
            let verdict = Self.check(output, feature: feature, target: target, chunker: chunker)
            result.outcome = verdict.failure == nil ? "pass" : "fail"
            result.failure = verdict.failure
            result.excerpt = verdict.excerpt
        } catch {
            result.failure = "error:" + Self.errorName(error)
            if let ai = error as? AIError, ai == .other(AFMMessages.cloudCallCeiling(language: language)) {
                result.outcome = "skippedCloudCeiling"
            }
        }
        result.seconds = Date().timeIntervalSince(started)
        let after = usage.snapshot
        result.onDeviceCalls = after.onDeviceCalls - before.onDeviceCalls
        result.cloudCalls = after.cloudCalls - before.cloudCalls
        return result
    }

    // MARK: Pass criteria (SPEC-rsvp-mac-standalone-app)

    private static func check(_ output: String, feature: PromptFeature, target: Int, chunker: BudouXChunker) -> (failure: String?, excerpt: String?) {
        switch feature {
        case .summary:
            let plain = TextCleaner.removingMarkdownSyntax(from: output).trimmingCharacters(in: .whitespacesAndNewlines)
            let excerpt = redact(String(plain.prefix(80)))
            if plain.isEmpty { return ("empty", excerpt) }
            if output.range(of: #"(?m)^\s{0,3}#{1,6}\s|^\s*[-*+•]\s|^\s*\d+[.)]\s"#, options: .regularExpression) != nil { return ("markdown", excerpt) }
            if TextCleaner.removingURLs(from: output) != output.trimmingCharacters(in: .whitespacesAndNewlines) { return ("url", excerpt) }
            if chunker.chunks(for: plain).isEmpty { return ("no-tokens", excerpt) }
            return (nil, excerpt)
        case .quiz:
            guard let quiz = try? Quiz.decode(output) else { return ("quiz-invalid", nil) }
            let excerpt = quiz.questions.first.map { redact(String($0.question.prefix(80))) }
            switch QuizQuestionCount.outcome(target: target, generated: quiz.questions.count) {
            case .insufficient: return ("quiz-count-below-minimum", excerpt)
            case .accept: break
            }
            if quiz.questions.count > target { return ("quiz-count-above-target", excerpt) }
            return (nil, excerpt)
        case .diagram:
            do {
                _ = try DiagramHTMLValidator.prepare(output)
                return (nil, nil)
            } catch let error as DiagramHTMLError {
                return ("diagram-\(error)", nil)
            } catch {
                return ("diagram-invalid", nil)
            }
        }
    }

    private static func errorName(_ error: Error) -> String {
        guard let ai = error as? AIError else { return error is CancellationError ? "cancelled" : "unknown" }
        switch ai {
        case .contentRestricted: return "contentRestricted"
        case .contextExceeded: return "contextExceeded"
        case .unsupportedLanguage: return "unsupportedLanguage"
        case .rateLimited: return "rateLimited"
        case .networkOrTimeout: return "networkOrTimeout"
        case .cliOrAuth: return "cliOrAuth"
        case .other(let message):
            let insufficient = ResolvedLanguage.allCases.flatMap { language in
                (0..<QuizQuestionCount.minimumCount).map { AFMMessages.insufficientQuestions(generated: $0, language: language) }
            }
            return insufficient.contains(message) ? "insufficientQuestions" : "other"
        }
    }

    // MARK: Report

    private static func aggregate(_ items: [ItemResult]) -> [Aggregate] {
        var result: [Aggregate] = []
        for (feature, path) in [("summary", Path.cloudOff), ("summary", .cloudOn), ("quiz", .cloudOff), ("quiz", .cloudOn), ("diagram", .cloudOn)] {
            let group = items.filter { $0.feature == feature && $0.path == path }
            let attempted = group.filter { $0.outcome != "skippedCloudCeiling" && $0.outcome != "skippedNoEntitlement" }
            let skippedCeiling = group.filter { $0.outcome == "skippedCloudCeiling" }.count
            let skippedEntitlement = group.filter { $0.outcome == "skippedNoEntitlement" }.count
            let passed = attempted.filter { $0.outcome == "pass" }.count
            let rate = attempted.isEmpty ? 0 : Double(passed) / Double(attempted.count)
            let threshold = feature == "diagram" ? diagramThreshold : passRateThreshold
            var failures: [String: Int] = [:]
            for item in attempted where item.outcome == "fail" { failures[item.failure ?? "unknown", default: 0] += 1 }
            result.append(Aggregate(
                feature: feature, path: path, attempted: attempted.count, passed: passed,
                skippedCloudCeiling: skippedCeiling, skippedNoEntitlement: skippedEntitlement,
                passRate: (rate * 1000).rounded() / 1000,
                threshold: (threshold * 1000).rounded() / 1000,
                meetsThreshold: !attempted.isEmpty && attempted.count == group.count && rate >= threshold,
                failures: failures,
                averageOutputCharacters: attempted.isEmpty ? 0 : attempted.map(\.outputCharacters).reduce(0, +) / attempted.count,
                averageSeconds: attempted.isEmpty ? 0 : ((attempted.map(\.seconds).reduce(0, +) / Double(attempted.count)) * 10).rounded() / 10
            ))
        }
        return result
    }

    /// Removes anything that could identify a person or a machine before text enters the report.
    static func redact(_ text: String) -> String { AFMPrivacyPatterns.redact(text) }

    private static func emit(_ report: Report, environment: [String: String]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(report)
        let json = String(decoding: data, as: UTF8.self)

        XCTAssertFalse(AFMPrivacyPatterns.containsLocalPath(json), "the report must not contain local paths")
        XCTAssertNil(json.range(of: AFMPrivacyPatterns.emailPattern, options: .regularExpression), "the report must not contain an email address")

        if let path = environment["RSVP_AFM_BENCHMARK_REPORT"], !path.isEmpty {
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        } else {
            print("AFM_BENCHMARK_REPORT_BEGIN\n\(json)\nAFM_BENCHMARK_REPORT_END")
        }
        for aggregate in report.aggregates {
            print("AFM_BENCHMARK \(aggregate.feature)/\(aggregate.path.rawValue): \(aggregate.passed)/\(aggregate.attempted) pass=\(aggregate.passRate) threshold=\(aggregate.threshold) ok=\(aggregate.meetsThreshold)")
        }
        print("AFM_BENCHMARK calls: onDevice=\(report.onDeviceCalls) cloud=\(report.cloudCalls) ceiling=\(report.cloudCallCeiling)")
    }
}
