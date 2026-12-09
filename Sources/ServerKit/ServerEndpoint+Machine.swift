import Foundation

extension ServerEndpoint {
    /// Runs `hc machine` with `arguments`, which end in `--json`, and `environment` added to the server's, and returns
    /// what it printed. Blocks the calling thread up to `timeout` seconds, or until `deadline` when given, which it reads
    /// again as it waits. A cancelled `deadline` ends `hc`'s process group and throws `CancellationError`. Throws `refused`
    /// with the server's kind and message, and `commandFailed` when `hc` cannot run or finish.
    public func machine(
        _ arguments: [String], within timeout: TimeInterval, until deadline: (any CommandDeadline)? = nil,
        adding environment: [String: String]
    ) throws -> Data {
        do {
            return try run(["machine"] + arguments, within: timeout, until: deadline, adding: environment)
        } catch ServerError.commandFailed(let command, let detail) {
            throw Self.refusal(printed: detail) ?? ServerError.commandFailed(command: command, detail: detail)
        }
    }

    // `hc --json` prints a refusal as `{"error":{"kind":…,"message":…}}` on stderr.
    static func refusal(printed: String) -> ServerError? {
        for line in printed.split(whereSeparator: \.isNewline).reversed() {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                let error = object["error"] as? [String: Any], let kind = error["kind"] as? String,
                let message = error["message"] as? String
            else { continue }
            return .refused(kind: kind, message: message)
        }
        return nil
    }
}
