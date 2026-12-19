import Foundation
import RSVPCore

/// Where the app keeps its settings, history and prompts.
///
/// Debug builds honor `RSVP_DATA_ROOT` (an absolute path) so the UI smoke test can run a
/// second copy without touching the owner's data. Release builds always use the standard places.
struct AppDataLocation: Equatable {
    static let overrideEnvironmentKey = "RSVP_DATA_ROOT"
    static let overrideDefaultsSuiteName = "com.rsvpclipboard.app.uitest"

    let overrideRoot: URL?
    let supportDirectory: URL

    var historyFileURL: URL { supportDirectory.appendingPathComponent("history.json") }
    /// Obsidian's vault list. Under an override the smoke test supplies its own synthetic one.
    var obsidianConfigURL: URL {
        overrideRoot?.appendingPathComponent("obsidian.json") ?? NoteReferenceLoader.defaultObsidianConfigURL
    }
    var defaultsSuiteName: String? { overrideRoot == nil ? nil : Self.overrideDefaultsSuiteName }

    static var honorsOverrideInThisBuild: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    static var current: AppDataLocation {
        resolve(environment: ProcessInfo.processInfo.environment, honorsOverride: honorsOverrideInThisBuild)
    }

    static func resolve(environment: [String: String], honorsOverride: Bool) -> AppDataLocation {
        if honorsOverride,
           let value = environment[overrideEnvironmentKey],
           value.hasPrefix("/") {
            let root = URL(fileURLWithPath: value, isDirectory: true)
            return AppDataLocation(
                overrideRoot: root,
                supportDirectory: root.appendingPathComponent("Application Support", isDirectory: true)
            )
        }
        return AppDataLocation(overrideRoot: nil, supportDirectory: PromptStore.defaultBaseDirectory)
    }

    /// The defaults to read and write: a separate suite under an override, otherwise `.standard`.
    func makeDefaults() -> UserDefaults? {
        guard let suiteName = defaultsSuiteName else { return .standard }
        return UserDefaults(suiteName: suiteName)
    }
}
