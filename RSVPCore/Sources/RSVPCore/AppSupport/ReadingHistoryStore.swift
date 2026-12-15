import Foundation

public enum ReadingHistoryStoreError: Error, Equatable, Sendable {
    case sessionNotFound(index: Int)
}

/// JSON-file storage of finished reading sessions.
/// Dates are stored as ISO-8601, which keeps whole seconds only.
public struct ReadingHistoryStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL = ReadingHistoryStore.defaultFileURL) {
        self.fileURL = fileURL
    }

    public static var defaultFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/RSVP Clipboard/history.json")
    }

    /// All stored sessions, or an empty list when no history file exists.
    public func load() throws -> [ReadingSession] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let data = try Data(contentsOf: fileURL)
        return try Self.makeDecoder().decode([ReadingSession].self, from: data)
    }

    /// Appends a session and returns its index.
    public func append(_ session: ReadingSession) throws -> Int {
        var sessions = try load()
        sessions.append(session)
        try save(sessions)
        return sessions.count - 1
    }

    /// Adds a quiz attempt to the session at `index`.
    public func appendQuizAttempt(_ attempt: QuizAttempt, toSessionAt index: Int) throws {
        var sessions = try load()
        guard sessions.indices.contains(index) else {
            throw ReadingHistoryStoreError.sessionNotFound(index: index)
        }
        sessions[index].quizAttempts.append(attempt)
        try save(sessions)
    }

    /// Removes the history file. A later `load()` returns an empty list.
    public func deleteAll() throws {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        try FileManager.default.removeItem(at: fileURL)
    }

    public func exportCSV() throws -> String {
        ReadingHistoryCSV.make(try load())
    }

    private func save(_ sessions: [ReadingSession]) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(sessions).write(to: fileURL, options: .atomic)
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
