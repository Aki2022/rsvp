import Foundation
import Observation
import RSVPCore

/// Device-only trial. There is no upload queue or persistent identifier.
@MainActor @Observable
final class LocalMetrics {
    struct Counts: Codable, Equatable {
        var readings = 0
        var spoken = 0
        var correct = 0
        var questions = 0
    }

    static let key = "rsvp.settings.localMetrics.v1"
    private let defaults: UserDefaults
    private let now: () -> Date
    private var days: [Int: Counts] = [:]
    @ObservationIgnored private var expiry: Task<Void, Never>?
    private(set) var consent: UUID?
    var enabled: Bool { consent != nil }
    var total: Counts {
        days.values.reduce(into: Counts()) { sum, day in
            sum.readings += day.readings
            sum.spoken += day.spoken
            sum.correct += day.correct
            sum.questions += day.questions
        }
    }

    init(defaults: UserDefaults, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
        guard let data = defaults.data(forKey: Self.key) else { return }
        guard let decoded = try? JSONDecoder().decode([Int: Counts].self, from: data),
              decoded.values.allSatisfy({ day in
                  (0...Int.max / 90).contains(day.readings) && (0...day.readings).contains(day.spoken)
                  && (0...Int.max / 90).contains(day.questions) && (0...day.questions).contains(day.correct)
              }) else {
            defaults.removeObject(forKey: Self.key)
            return
        }
        days = decoded
        consent = UUID()
        prune()
    }

    func setEnabled(_ value: Bool) {
        guard enabled != value else { return }
        expiry?.cancel()
        days = [:]
        consent = value ? UUID() : nil
        if value { prune() } else { defaults.removeObject(forKey: Self.key) }
    }

    func recordReading(speech: Bool, consent id: UUID) {
        guard id == consent else { return }
        let day = today
        days[day, default: Counts()].readings += 1
        if speech { days[day, default: Counts()].spoken += 1 }
        prune()
    }

    func recordQuiz(correct: Int, questions: Int, consent id: UUID) {
        guard id == consent, questions > 0, questions <= Quiz.maximumQuestionCount, (0...questions).contains(correct) else { return }
        let day = today
        days[day, default: Counts()].correct += correct
        days[day, default: Counts()].questions += questions
        prune()
    }

    private var today: Int { Int(floor(now().timeIntervalSince1970 / 86400)) }

    func prune() {
        guard enabled else { return }
        let day = today
        days = days.filter { (day - 89...day).contains($0.key) }
        guard let data = try? JSONEncoder().encode(days) else {
            setEnabled(false)
            return
        }
        defaults.set(data, forKey: Self.key)
        expiry?.cancel()
        let delay = max(1, Double(day + 1) * 86400 - now().timeIntervalSince1970)
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            self?.prune()
        }
    }
}
