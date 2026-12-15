import Foundation

/// Failures that happen before a CLI child process starts. Callers map them to safe messages.
enum CLIProcessError: Error, Equatable, Sendable {
    case launchFailed
}

/// What a finished CLI child produced. Output is bounded; the rest is counts only.
struct CLIProcessResult: Equatable, Sendable {
    let status: Int32
    let standardOutput: Data
    let standardOutputByteCount: Int
    let standardOutputTruncated: Bool
    let standardError: Data
    let standardErrorByteCount: Int
    let inputFailed: Bool
}

/// Owns one child process so that another thread can stop it, for example when the task is cancelled.
final class CLIProcessSession: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelRequested = false

    var isCancelled: Bool {
        lock.withLock { cancelRequested }
    }

    /// Stops the child if it is running. A child that has not started yet will not start.
    func cancel() {
        lock.withLock {
            cancelRequested = true
            terminateLocked()
        }
    }

    /// Stops the child only, used when its output exceeds the allowed size.
    func terminateChild() {
        lock.withLock { terminateLocked() }
    }

    func launch(_ process: Process) throws {
        try lock.withLock {
            guard !cancelRequested else { throw CancellationError() }
            do {
                try process.run()
            } catch {
                throw CLIProcessError.launchFailed
            }
            self.process = process
        }
    }

    func release() {
        lock.withLock { process = nil }
    }

    private func terminateLocked() {
        if let process, process.isRunning {
            process.terminate()
        }
    }
}

/// Runs a CLI child with a closed stdin, bounded stdout and stderr, and an explicit environment.
/// Blocking: call it from `runInBackground`, never from the main actor.
enum CLIProcessRunner {
    private static let readChunkSize = 64 * 1024

    static func run(
        executable: URL,
        arguments: [String],
        environment: [String: String],
        currentDirectory: URL,
        standardInput: Data,
        standardOutputLimit: Int?,
        standardErrorLimit: Int,
        session: CLIProcessSession
    ) throws -> CLIProcessResult {
        let process = Process()
        let inputPipe = Pipe()
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = currentDirectory
        process.standardInput = inputPipe
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        // A child that exits before reading its input must make the write fail with EPIPE, not raise SIGPIPE.
        _ = fcntl(inputPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try session.launch(process)

        let inputHandle = UncheckedBox(value: inputPipe.fileHandleForWriting)
        let outputHandle = UncheckedBox(value: outputPipe.fileHandleForReading)
        let errorHandle = UncheckedBox(value: errorPipe.fileHandleForReading)
        let inputFailure = LockedBox(false)
        let outputCapture = LockedBox(ByteCapture(limit: standardOutputLimit))
        let errorCapture = LockedBox(ByteCapture(limit: standardErrorLimit))
        let group = DispatchGroup()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let handle = inputHandle.value
            var failed = false
            do {
                try handle.write(contentsOf: standardInput)
            } catch {
                failed = true
            }
            try? handle.close()
            inputFailure.withValue { $0 = failed }
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let handle = outputHandle.value
            while true {
                let chunk = handle.readData(ofLength: readChunkSize)
                if chunk.isEmpty { break }
                let exceeded = outputCapture.withValue { $0.append(chunk) }
                // Stop a runaway child, but keep draining so that it can exit cleanly.
                if exceeded { session.terminateChild() }
            }
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let handle = errorHandle.value
            while true {
                let chunk = handle.readData(ofLength: readChunkSize)
                if chunk.isEmpty { break }
                _ = errorCapture.withValue { $0.append(chunk) }
            }
            group.leave()
        }

        group.wait()
        process.waitUntilExit()
        session.release()

        if session.isCancelled { throw CancellationError() }

        let output = outputCapture.withValue { $0 }
        let error = errorCapture.withValue { $0 }
        return CLIProcessResult(
            status: process.terminationStatus,
            standardOutput: output.data,
            standardOutputByteCount: output.byteCount,
            standardOutputTruncated: output.isTruncated,
            standardError: error.data,
            standardErrorByteCount: error.byteCount,
            inputFailed: inputFailure.withValue { $0 }
        )
    }

    /// Runs blocking CLI work off the cooperative pool. Cancelling the task terminates the child.
    static func runInBackground<T: Sendable>(
        _ work: @escaping @Sendable (CLIProcessSession) throws -> T
    ) async throws -> T {
        let session = CLIProcessSession()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        continuation.resume(returning: try work(session))
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            session.cancel()
        }
    }
}

/// A fresh empty directory for one CLI run, so that the CLI never sees the app's or the repository's files.
enum CLIWorkingDirectory {
    static func makeEmpty() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("rsvp-cli-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }
}

/// Collects up to `limit` bytes and reports the first chunk that goes past it. Counts every byte.
private struct ByteCapture {
    let limit: Int?
    private(set) var data = Data()
    private(set) var byteCount = 0
    private(set) var isTruncated = false

    init(limit: Int?) {
        self.limit = limit
    }

    /// Returns true only for the chunk that first exceeds the limit.
    mutating func append(_ chunk: Data) -> Bool {
        byteCount += chunk.count
        guard let limit else {
            data.append(chunk)
            return false
        }
        let room = max(0, limit - data.count)
        if room > 0 {
            data.append(chunk.prefix(room))
        }
        guard byteCount > limit, !isTruncated else { return false }
        isTruncated = true
        return true
    }
}

private struct UncheckedBox<Value>: @unchecked Sendable {
    let value: Value
}

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func withValue<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result {
        try lock.withLock { try body(&value) }
    }
}
