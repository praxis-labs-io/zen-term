import Foundation

// The file work of a carry, run as `sh` on the worktree's machine so it reaches another machine as it does this Mac.
public nonisolated enum CarryScript {
    public struct Facts: Equatable, Sendable {

        public init(kind: Kind, resolved: String) {
            self.kind = kind
            self.resolved = resolved
        }
        public enum Kind: Equatable, Sendable {
            case missing
            case file
            case directory
            case danglingLink
        }

        public let kind: Kind
        // The path with every link resolved, or its deepest existing ancestor's when it is missing.
        public let resolved: String

        public var exists: Bool { kind == .file || kind == .directory }
        public var isEntry: Bool { kind != .missing }
    }

    public struct Failed: Error, LocalizedError, Equatable, Sendable {
        public let reason: String

        public init(reason: String) {
            self.reason = reason
        }

        public var errorDescription: String? { reason }
    }

    // `machine.exec`'s ceiling: a cloned `node_modules` takes seconds, a copied one on Linux can take minutes.
    public static let longestRun: TimeInterval = 600
    // Each path costs a `realpath` subshell, and a tracked folder adds two paths per ignored file.
    private static let factsTimeoutPerPath: TimeInterval = 0.05

    public static let factsScript = """
        for p do
          if [ -d "$p" ]; then k=d; elif [ -e "$p" ]; then k=f; elif [ -L "$p" ]; then k=l; else k=-; fi
          a=$p
          while [ ! -e "$a" ] && [ ! -L "$a" ]; do a=$(dirname -- "$a"); done
          r=$(realpath -- "$a" 2>/dev/null) || r=$(realpath -- "$(dirname -- "$a")")/$(basename -- "$a")
          printf '%s\\0%s\\0' "$k" "$r"
        done
        """

    // Pairs of source and destination; a destination already there is left alone and printed, and a failure takes back the rest.
    public static let copyScript = """
        clone=; [ "$(uname)" = Darwin ] && clone=-c
        left=$(($# / 2))
        while [ "$left" -gt 0 ]; do
          from=$1 to=$2; shift 2; left=$((left - 1))
          if [ -e "$to" ] || [ -L "$to" ]; then printf '%s\\0' "$to"; continue; fi
          set -- "$@" "$to"
          if ! mkdir -p -- "$(dirname -- "$to")" || ! cp $clone -pR -- "$from" "$to"; then
            shift $((left * 2))
            for written do rm -rf -- "$written"; done
            exit 1
          fi
        done
        """

    public static func facts(of paths: [URL], on machine: Machine) -> Result<[Facts], Failed> {
        guard !paths.isEmpty else { return .success([]) }
        let argv = ["sh", "-c", factsScript, "sh"] + paths.map(\.path)
        let timeout = min(longestRun, 30 + Double(paths.count) * factsTimeoutPerPath)
        switch MachineCommand.run(argv, in: nil, on: machine, timeout: timeout) {
        case .failure(let error):
            return .failure(Failed(reason: error.localizedDescription))
        case .success(let output):
            guard output.status == 0, let facts = parse(output.stdout), facts.count == paths.count else {
                return .failure(Failed(reason: "its files couldn't be checked"))
            }
            return .success(facts)
        }
    }

    // Answers the destinations it found already there; a run ended from outside skips the script's own undo, so undo here.
    public static func copy(_ pairs: [(from: URL, to: URL)], on machine: Machine) -> Result<Set<String>, Failed> {
        let argv = ["sh", "-c", copyScript, "sh"] + pairs.flatMap { [$0.from.path, $0.to.path] }
        switch MachineCommand.run(argv, in: nil, on: machine, timeout: longestRun) {
        case .failure(let error):
            _ = MachineCommand.run(
                ["rm", "-rf", "--"] + pairs.map(\.to.path), in: nil, on: machine, timeout: longestRun)
            let reason =
                error is Subprocess.TimedOut
                ? "it ran past \(Int(longestRun / 60)) minutes" : error.localizedDescription
            return .failure(Failed(reason: reason))
        case .success(let output):
            guard output.status == 0 else { return .failure(Failed(reason: reason(from: output.stderr))) }
            return .success(Set(output.stdout.split(separator: "\0").map(String.init)))
        }
    }

    // `cp: /path/to/file: Permission denied` names a path the person already sees in the entry; keep the cause.
    private static func reason(from stderr: String) -> String {
        guard let line = stderr.split(separator: "\n").first(where: { !$0.isEmpty }) else { return "the copy failed" }
        guard let cause = line.components(separatedBy: ": ").last, !cause.isEmpty else { return String(line) }
        return cause
    }

    private static func parse(_ stdout: String) -> [Facts]? {
        let fields = stdout.split(separator: "\0", omittingEmptySubsequences: false)
        let complete = fields.last == "" ? fields.dropLast() : fields[...]
        guard complete.count.isMultiple(of: 2) else { return nil }
        var facts: [Facts] = []
        var index = complete.startIndex
        while index < complete.endIndex {
            let kind: Facts.Kind
            switch complete[index] {
            case "d": kind = .directory
            case "f": kind = .file
            case "l": kind = .danglingLink
            case "-": kind = .missing
            default: return nil
            }
            facts.append(Facts(kind: kind, resolved: String(complete[index + 1])))
            index += 2
        }
        return facts
    }
}
