import Foundation

/// How long each chunk stays on screen. Platform-neutral layer:
/// behavior is fixed by Fixtures/neutral/timing.json.
public enum ReadingTiming {
    public static let defaultWordsPerMinute = 300
    public static let minimumWordsPerMinute = 30
    public static let maximumWordsPerMinute = 1200
    public static let speedStep = 25

    public static func displayDuration(for chunk: String, wordsPerMinute: Int) -> TimeInterval {
        let baseInterval = 60.0 / Double(max(wordsPerMinute, 1))
        let characterCount = chunk.count
        let lengthMultiplier = min(1.8, max(1.0, sqrt(Double(characterCount) / 8.0)))

        if chunk.rangeOfCharacter(from: CharacterSet(charactersIn: ".!?。！？")) != nil {
            return baseInterval * lengthMultiplier * 2.0
        }

        if chunk.rangeOfCharacter(from: CharacterSet(charactersIn: ",;:、，；：")) != nil {
            return baseInterval * lengthMultiplier * 1.45
        }

        return baseInterval * lengthMultiplier
    }

    /// Clamps a speed to the supported range.
    public static func clamped(_ wordsPerMinute: Int) -> Int {
        min(max(wordsPerMinute, minimumWordsPerMinute), maximumWordsPerMinute)
    }
}
