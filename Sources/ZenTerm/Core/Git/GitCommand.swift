import Foundation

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

    private static let availability = NSLock()
    nonisolated(unsafe) private static var wasAvailable = false
    private static let availabilityProbeTimeout: TimeInterval = 10

    // `xcode-select -p`, not the `/usr/bin/git` shim that prompts to install CLT; only a yes is cached.
    static var isAvailable: Bool {
        if availability.withLock({ wasAvailable }) { return true }
        let probe = Subprocess.run(
            URL(fileURLWithPath: "/usr/bin/xcode-select"), ["-p"], timeout: availabilityProbeTimeout)
        guard (try? probe.get().status) == 0 else { return false }
        availability.withLock { wasAvailable = true }
        return true
    }

    // The Xcode check is this Mac's: another machine answers a missing git as a failed run.
    static func run(_ args: [String], in dir: URL, on machine: Machine, bound: Bound = .read) -> Result<String, Error> {
        guard machine != .thisMac || isAvailable else {
            return .failure(Failure(status: -1, stderr: "git is not available."))
        }
        let timeout = bound.seconds
        return MachineCommand.run(["git"] + args, in: dir, on: machine, timeout: timeout)
            .mapError { $0 is Subprocess.TimedOut ? TimedOut(after: timeout) : $0 }
            .flatMap { output in
                guard output.status == 0 else {
                    return .failure(Failure(status: output.status, stderr: output.stderr))
                }
                return .success(output.stdout)
            }
    }
}
