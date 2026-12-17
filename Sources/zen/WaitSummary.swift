import ControlProtocol

// A wait's answer as `zen wait --pretty` prints it: one `key: value` line per fact, and anything a program or a
// page wrote kept to one line or indented, so it never reads as a key.
enum WaitSummary {
    static let longest = 9

    static func text(_ result: WaitResult) throws -> String {
        var lines = ["reason: \(reason(of: result))"]
        if let sender = sender(of: result) { lines.append("from: \(sender)") }
        if let value = result.value { lines.append("value: \(try JSONOutput.line(value))") }
        if let url = result.url { lines.append("url: \(oneLine(url))") }
        if let pane = result.pane { lines += facts(of: pane) }
        if result.reason == .exited, result.children == nil {
            lines.append("program exit code: \(exitCode(result.exitCode))")
            if let end = result.endedByUser { lines.append("ended by user: \(end)") }
        }
        if result.reason == .timeout, let capped = result.timeoutCapped {
            lines.append("timeout capped: \(capped) seconds")
        }
        if let text = result.text {
            lines += output(text, savedIn: result.outputFile, of: result.pane, room: longest - lines.count)
        }
        if let children = result.children { lines += self.lines(children) }
        return lines.joined(separator: "\n")
    }

    static func text(_ run: PaneRunResult) -> String {
        (["pane: \(run.address)"] + firstTask(run.firstTask)).joined(separator: "\n")
    }

    // A page's message is the value printed here. Any other reaches the caller's pane as input.
    private static func reason(of result: WaitResult) -> String {
        let arrives = result.reason == .message && result.value == nil
        return result.reason.rawValue + (arrives ? ", arrives as your input" : "")
    }

    // A message with no sender is one a person typed, except a page's, which has a value.
    private static func sender(of result: WaitResult) -> String? {
        if let from = result.from { return label(from, result.fromName) }
        guard result.reason == .message else { return nil }
        return result.value == nil ? "the user" : result.pane.map(label)
    }

    private static func facts(of pane: ListResult.Pane) -> [String] {
        var lines = ["pane: \(label(pane))"] + firstTask(pane.firstTask)
        if let agent = pane.agent {
            lines.append("status: \(status(of: agent))")
            if let text = statusText(agent) { lines.append("status text: \(text)") }
        }
        return lines
    }

    private static func firstTask(_ task: FirstTask?) -> [String] {
        guard let task, !task.sent else { return [] }
        let reason = task.reason.map { ", \($0.rawValue)" } ?? ""
        guard task.kept == true else {
            return ["first task: not sent" + (task.why.map { ", \(oneLine($0))" } ?? reason)]
        }
        let screen = (task.text ?? "").split(whereSeparator: \.isNewline).map { "  \($0)" }
        return ["first task: kept\(reason), sent once the agent is ready: don't send it again"]
            + (screen.isEmpty ? [] : ["screen:"] + screen)
    }

    private static func output(
        _ text: String, savedIn file: String?, of pane: ListResult.Pane?, room: Int
    ) -> [String] {
        let printed = text.split(whereSeparator: \.isNewline).filter { !$0.allSatisfy(\.isWhitespace) }
        guard !printed.isEmpty else { return file.map { ["output file: \($0)"] } ?? [] }
        let more =
            file.map { "output file: \($0)" }
            ?? (printed.count > room - 1 ? pane.map { "more output: \(read($0.argument))" } : nil)
        let shown = printed.suffix(room - (more == nil ? 1 : 2))
        return [more].compactMap { $0 } + ["last lines:"] + shown.map { "  \(oneLine($0))" }
    }

    private static func lines(_ children: [WaitResult.Child]) -> [String] {
        let closed = children.count { $0.closedByAgent }
        let children = children.filter { !$0.closedByAgent }
        let wrote = children.contains { $0.text?.contains { !$0.isWhitespace } == true }
        return (children.isEmpty ? [] : ["children:"]) + children.map { "  \(label($0.pane)): \(news(of: $0))" }
            + (closed > 0 ? ["closed by an agent: \(closed)"] : [])
            + (wrote ? ["more output: \(read("<pane>"))"] : [])
    }

    private static func news(of child: WaitResult.Child) -> String {
        if child.reason == .exited {
            let end = child.endedByUser.map { ", ended by user: \($0)" } ?? ""
            return "exited, program exit code \(exitCode(child.exitCode))\(end)"
        }
        let agent = child.pane.agent
        let words = [child.reason?.rawValue, agent.map(status)].compactMap { $0 }
        let facts = (words.isEmpty ? ["running"] : words) + firstTask(child.pane.firstTask).prefix(1)
        return facts.joined(separator: ", ") + (agent.flatMap(statusText).map { ", status text: \($0)" } ?? "")
    }

    private static func status(of agent: ListResult.Agent) -> String {
        (agent.status?.rawValue ?? agent.state.rawValue) + (agent.kind.map { " on \($0.rawValue)" } ?? "")
    }

    private static func statusText(_ agent: ListResult.Agent) -> String? {
        agent.msg.map(oneLine).flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func label(_ pane: ListResult.Pane) -> String { label(pane.argument, pane.name) }

    private static func label(_ argument: String, _ name: String?) -> String {
        [argument, name ?? ""].map(oneLine).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func exitCode(_ code: Int?) -> String { code.map(String.init) ?? "unknown" }

    private static func read(_ pane: String) -> String { "zen pane read \(pane) --lines \(ControlWire.exitLines)" }

    private static func oneLine(_ text: some StringProtocol) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ")
    }
}
