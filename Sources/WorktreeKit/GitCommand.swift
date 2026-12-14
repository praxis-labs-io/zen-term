import Dispatch
import Foundation
import Synchronization

// Blocking by design: callers own the hop off the main thread.
public nonisolated enum GitCommand {
    public struct Failure: Error, LocalizedError, Equatable, Sendable {
        public let status: Int32
        public let stderr: String

        public init(status: Int32, stderr: String) {
            self.status = status
            self.stderr = stderr
        }

        public var errorDescription: String? {
            let reason = Self.reason(in: stderr)
            return reason.isEmpty ? "git exited with \(status)." : reason
        }

        // Git writes progress to stderr beside the failure; only the `fatal:` or `error:` line is for a person.
        private static func reason(in stderr: String) -> String {
            let lines = stderr.split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard
                let named = lines.last(where: { $0.hasPrefix("fatal: ") || $0.hasPrefix("error: ") }),
                let body = named.range(of: ": ").map({ String(named[$0.upperBound...]) })
            else { return lines.last ?? "" }
            return body.prefix(1).uppercased() + body.dropFirst()
                + (body.hasSuffix(".") ? "" : ".")
        }
    }

    // A change gets minutes because checkout runs the repo's hooks and LFS downloads.
    public enum Bound: Sendable {
        case read
        case change

        public var seconds: TimeInterval {
            #if DEBUG
                if let override = Self.secondsOverrideForTesting { return override }
            #endif
            switch self {
            case .read: return 30
            case .change: return 300
            }
        }

        #if DEBUG
            nonisolated(unsafe) static var secondsOverrideForTesting: TimeInterval?
        #endif
    }

    public struct TimedOut: Error, LocalizedError, Equatable, Sendable {
        public let after: TimeInterval

        public init(after: TimeInterval) {
            self.after = after
        }

        public var errorDescription: String? {
            let duration = Duration.seconds(after).formatted(.units(allowed: [.minutes, .seconds], width: .wide))
            return "git timed out after \(duration)."
        }
    }

    private struct Availability {
        var isKnown = false
        var lastNo: Date?
    }

    private static let availability = Mutex(Availability())
    private static let availabilityProbeTimeout: TimeInterval = 10
    private static let noRecheckInterval: TimeInterval = 30

    // `xcode-select -p`, not the `/usr/bin/git` shim that prompts to install CLT; a no is rechecked every 30 s.
    public static var isAvailable: Bool {
        let known: Bool? = availability.withLock { state in
            if state.isKnown { return true }
            guard let lastNo = state.lastNo, Date().timeIntervalSince(lastNo) < noRecheckInterval else { return nil }
            return false
        }
        if let known { return known }
        #if os(macOS)
            let argv = ["xcode-select", "-p"]
        #else
            let argv = ["git", "--version"]
        #endif
        let probe = MachineCommand.run(argv, in: nil, on: .thisMac, timeout: availabilityProbeTimeout)
        let isAvailable = (try? probe.get().status) == 0
        availability.withLock {
            $0.isKnown = isAvailable
            $0.lastNo = isAvailable ? nil : Date()
        }
        return isAvailable
    }

    #if DEBUG
        public static func forgetAvailabilityForTesting() { availability.withLock { $0 = Availability() } }
    #endif

    public static func run(
        _ args: [String], in dir: URL, on machine: Machine, bound: Bound = .read, gate: Subprocess.LaunchGate? = nil
    ) -> Result<String, Error> {
        dispatchPrecondition(condition: .notOnQueue(.main))
        return output(args, in: dir, on: machine, bound: bound, gate: gate).flatMap { output in
            guard output.status == 0 else {
                return .failure(Failure(status: output.status, stderr: output.stderr))
            }
            return .success(output.stdout)
        }
    }

    // Callers read git's diagnostics, which a translated locale rewords.
    public static let inCLocale = ["env", "LC_ALL=C"]

    // The Xcode check is this Mac's: another machine answers a missing git as a failed run.
    public static func output(
        _ args: [String], in dir: URL?, on machine: Machine, bound: Bound = .read, gate: Subprocess.LaunchGate? = nil
    ) -> Result<Subprocess.Output, Error> {
        guard machine != .thisMac || isAvailable else {
            return .failure(Failure(status: -1, stderr: "git is not available."))
        }
        let timeout = bound.seconds
        return MachineCommand.run(inCLocale + ["git"] + args, in: dir, on: machine, timeout: timeout, gate: gate)
            .mapError { $0 is Subprocess.TimedOut ? TimedOut(after: timeout) : $0 }
    }
}
