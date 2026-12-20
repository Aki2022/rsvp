import AVFAudio
import Foundation
import RSVPCore

enum SpeechEvent: Sendable {
    case position(Int), finished, failed
}

@MainActor
protocol ReaderSpeech: AnyObject {
    func speak(_ phrase: SpeechPhrase, wpm: Int, onEvent: @escaping @MainActor @Sendable (SpeechEvent) -> Void)
    func stop()
}

/// AVSpeechSynthesizer reports UTF-16 offsets into the exact utterance.
struct SpeechPhrase {
    let start: Int
    let text: String
    let language: String
    private let offsets: [Int]
    var end: Int { start + offsets.count }

    init(tokens: [String], start: Int, fallback: ResolvedLanguage) {
        self.start = start
        var parts: [String] = []
        for token in tokens.dropFirst(start).prefix(40) {
            parts.append(token)
            if token.last.map({ "。！？.!?".contains($0) }) == true { break }
        }
        let japanese = (ContentLanguage.detect(parts.joined()) ?? fallback) == .japanese
        language = japanese ? "ja-JP" : "en-US"
        var string = ""
        var starts: [Int] = []
        for part in parts {
            if !japanese && !string.isEmpty { string += " " }
            starts.append(string.utf16.count)
            string += part
        }
        text = string
        offsets = starts
    }

    func index(at offset: Int) -> Int {
        start + (offsets.lastIndex(where: { $0 <= offset }) ?? 0)
    }
}

@MainActor
final class AppleReaderSpeech: ReaderSpeech {
    /// Use the full system range without saturating halfway through the Reader slider.
    static func rate(for wpm: Int) -> Float {
        let delta = ReadingTiming.clamped(wpm) - ReadingTiming.defaultWordsPerMinute
        let edge = delta < 0 ? ReadingTiming.minimumWordsPerMinute : ReadingTiming.maximumWordsPerMinute
        let limit = delta < 0 ? AVSpeechUtteranceMinimumSpeechRate : AVSpeechUtteranceMaximumSpeechRate
        let fraction = Float(delta) / Float(edge - ReadingTiming.defaultWordsPerMinute)
        return AVSpeechUtteranceDefaultSpeechRate + fraction * (limit - AVSpeechUtteranceDefaultSpeechRate)
    }

    private let synth = AVSpeechSynthesizer()
    private var delegate: SpeechDelegate?

    func speak(_ phrase: SpeechPhrase, wpm: Int, onEvent: @escaping @MainActor @Sendable (SpeechEvent) -> Void) {
        stop()
        guard let voice = AVSpeechSynthesisVoice(language: phrase.language) else {
            onEvent(.failed)
            return
        }
        let utterance = AVSpeechUtterance(string: phrase.text)
        utterance.voice = voice
        utterance.rate = Self.rate(for: wpm)
        delegate = SpeechDelegate(utterance, onEvent)
        synth.delegate = delegate
        synth.speak(utterance)
    }

    func stop() {
        synth.delegate = nil
        delegate = nil
        synth.stopSpeaking(at: .immediate)
    }
}

private final class SpeechDelegate: NSObject, AVSpeechSynthesizerDelegate {
    let utteranceID: ObjectIdentifier
    let receive: @MainActor @Sendable (SpeechEvent) -> Void

    init(_ utterance: AVSpeechUtterance, _ receive: @escaping @MainActor @Sendable (SpeechEvent) -> Void) {
        self.utteranceID = ObjectIdentifier(utterance)
        self.receive = receive
    }

    private func send(_ event: SpeechEvent, for source: AVSpeechUtterance) {
        guard ObjectIdentifier(source) == utteranceID else { return }
        DispatchQueue.main.async { [receive] in receive(event) }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange,
                           utterance: AVSpeechUtterance) {
        send(.position(range.location), for: utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        send(.finished, for: utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        send(.failed, for: utterance)
    }
}
