import Foundation
import os

// Blocking by design: callers own the hop off the main thread.
public nonisolated enum Subprocess {
    public struct Output: Equatable, Sendable {
        public let status: Int32
        public let stdout: String
        public let stderr: String

        public init(status: Int32, stdout: String, stderr: String) {
            self.status = status
            self.stdout = stdout
            self.stderr = stderr
        }
    }

    public struct TimedOut: Error {
        public init() {}
    }

    public struct Cancelled: Error {
        public init() {}
    }

    private static let killGrace: TimeInterval = 1

    // `close()` runs on the main thread, so it never waits on a spawn: a launch it overtakes stops its own child.
    public final class LaunchGate: Sendable {
        private let isOpen = OSAllocatedUnfairLock(initialState: true)

        public init() {}

        public var isClosed: Bool { !isOpen.withLock { $0 } }

        public func close() { isOpen.withLock { $0 = false } }

        public func launch(_ start: () throws -> Void, stop: () -> Void) throws -> Bool {
            guard !isClosed else { return false }
            try start()
            guard isClosed else { return true }
            stop()
            return false
        }
    }

    // Drains both pipes before waiting, or a child filling the 64K stderr buffer deadlocks.
    public static func run(
        _ executable: URL, _ args: [String], in dir: URL? = nil, timeout: TimeInterval? = nil,
        gate: LaunchGate? = nil
    ) -> Result<Output, Error> {
        let process = Process()
        process.executableURL = executable
        process.arguments = args
        if let dir { process.currentDirectoryURL = dir }

        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        // swiftlint:disable:next dispatch_semaphore - blocking by design: callers run it off the main thread and the cooperative pool
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }

        do {
            if let gate {
                let started = try gate.launch({ try process.run() }, stop: { stop(process, exited: exited) })
                guard started else { return .failure(Cancelled()) }
            } else {
                try process.run()
            }
        } catch {
            return .failure(error)
        }

        let drained = DispatchGroup()
        let outDrain = Drain(out, group: drained)
        let errDrain = Drain(err, group: drained)
        let deadline: DispatchTime = timeout.map { .now() + $0 } ?? .distantFuture
        guard drained.wait(timeout: deadline) == .success, exited.wait(timeout: deadline) == .success else {
            stop(process, exited: exited)
            return .failure(TimedOut())
        }

        return .success(
            Output(
                status: process.terminationStatus,
                stdout: String(decoding: outDrain.data, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                stderr: String(decoding: errDrain.data, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    // `Process` makes the child a group leader, so signalling the group also stops the hooks it started.
    private static func stop(_ process: Process, exited: DispatchSemaphore) {
        let group = -process.processIdentifier
        kill(group, SIGTERM)
        let exitedInGrace = exited.wait(timeout: .now() + killGrace) == .success
        kill(group, SIGKILL)
        if !exitedInGrace { exited.wait() }
    }

    // Its own thread, not the global pool: a saturated pool never runs the read and the wait never returns.
    private final class Drain: @unchecked Sendable {
        private(set) var data = Data()

        init(_ pipe: Pipe, group: DispatchGroup) {
            group.enter()
            Thread { [self] in
                data = pipe.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }.start()
        }
    }
}
