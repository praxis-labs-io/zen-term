import Foundation
import os

// Blocking by design: callers own the hop off the main thread.
nonisolated enum GitCommand {
    struct Failure: Error, LocalizedError, Equatable {
        let status: Int32
        let stderr: String

        var errorDescription: String? {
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
    enum Bound {
        case read
        case change

        var seconds: TimeInterval {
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

    struct TimedOut: Error, LocalizedError, Equatable {
        let after: TimeInterval

        var errorDescription: String? {
            let formatter = DateComponentsFormatter()
            formatter.unitsStyle = .full
            formatter.allowedUnits = [.minute, .second]
            return "git timed out after \(formatter.string(from: after) ?? "\(Int(after)) seconds")."
        }
    }

    private struct Availability {
        var isKnown = false
        var lastNo: Date?
    }

    private static let availability = OSAllocatedUnfairLock(initialState: Availability())
    private static let availabilityProbeTimeout: TimeInterval = 10
    private static let noRecheckInterval: TimeInterval = 30

    // `xcode-select -p`, not the `/usr/bin/git` shim that prompts to install CLT; a no is rechecked every 30 s.
    static var isAvailable: Bool {
        let known: Bool? = availability.withLock { state in
            if state.isKnown { return true }
            guard let lastNo = state.lastNo, Date().timeIntervalSince(lastNo) < noRecheckInterval else { return nil }
            return false
        }
        if let known { return known }
        let probe = MachineCommand.run(
            ["xcode-select", "-p"], in: nil, on: .thisMac, timeout: availabilityProbeTimeout)
        let isAvailable = (try? probe.get().status) == 0
        availability.withLock {
            $0.isKnown = isAvailable
            $0.lastNo = isAvailable ? nil : Date()
        }
        return isAvailable
    }

    #if DEBUG
        static func forgetAvailabilityForTesting() { availability.withLock { $0 = Availability() } }
    #endif

    static func run(
        _ args: [String], in dir: URL, on machine: Machine, bound: Bound = .read, gate: Subprocess.LaunchGate? = nil
    ) -> Result<String, Error> {
        output(args, in: dir, on: machine, bound: bound, gate: gate).flatMap { output in
            guard output.status == 0 else {
                return .failure(Failure(status: output.status, stderr: output.stderr))
            }
            return .success(output.stdout)
        }
    }

    // Callers read git's diagnostics, which a translated locale rewords.
    static let inCLocale = ["env", "LC_ALL=C"]

    // The Xcode check is this Mac's: another machine answers a missing git as a failed run.
    static func output(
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
