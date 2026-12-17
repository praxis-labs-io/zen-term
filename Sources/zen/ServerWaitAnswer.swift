import ControlProtocol
import ServerKit

// A server wait in the shape `zen wait` prints and takes its exit code from, with each pane as `pane get` lists it.
enum ServerWaitAnswer {
    static func pane(
        _ wait: ServerWait, in panes: ServerPanes, exitText: (String) async throws -> String
    ) async throws(ZenFailure) -> WaitResult {
        guard let terminal = panes.terminal(at: wait.terminal) else {
            throw ServerLayout.failure(.notFound, "There is no pane \(wait.terminal).")
        }
        let reason = paneReason(wait.reason)
        let exited = reason == .exited
        return WaitResult(
            reason: reason, exitCode: exited ? wait.exitCode.map(Int.init) : nil,
            text: exited ? try await read(wait.terminal, exitText) : nil,
            endedByUser: exited ? wait.endedByUser?.rawValue : nil, from: wait.from,
            fromName: senderName(wait, in: panes),
            pane: panes.listing(terminal))
    }

    // Marks a pane an agent closed, except in the news that ended an `any` wait: zen-server counts the caller's own
    // closes as seen, so a closed pane there is one another agent closed.
    static func children(
        _ wait: ServerWait, _ mode: WaitChildren, in panes: ServerPanes, exitText: (String) async throws -> String
    ) async throws(ZenFailure) -> WaitResult {
        let isNews = mode == .any && wait.reason == "children"
        var children: [WaitResult.Child] = []
        for child in wait.children {
            guard let terminal = panes.terminal(at: child.terminal) else { continue }
            let reason = childReason(child.reason)
            let exited = reason == .exited
            children.append(
                WaitResult.Child(
                    reason: reason, exitCode: exited ? child.exitCode.map(Int.init) : nil,
                    text: exited ? try await read(child.terminal, exitText) : nil,
                    endedByUser: exited ? child.endedByUser?.rawValue : nil, pane: panes.listing(terminal),
                    closedByAgent: !isNews && terminal.reason == "killed" && terminal.endedByUser == nil))
        }
        return WaitResult(
            reason: childrenReason(wait.reason, mode, children), from: wait.from, fromName: senderName(wait, in: panes),
            children: children)
    }

    private static func senderName(_ wait: ServerWait, in panes: ServerPanes) -> String? {
        wait.from.flatMap(panes.terminal(at:)).flatMap { panes.listing($0).name }
    }

    // A full-screen program leaves blank rows between its text and its prompt, so its reads count only rows with text.
    static func lastLines(_ text: String, count: Int, countingBlank: Bool = true) -> String {
        var lines = text.components(separatedBy: "\n")
        while let last = lines.last, last.allSatisfy(\.isWhitespace) { lines.removeLast() }
        if countingBlank { return lines.suffix(count).joined(separator: "\n") }
        let first = lines.indices.filter { !lines[$0].allSatisfy(\.isWhitespace) }.suffix(count).first
        return lines[(first ?? lines.endIndex)...].joined(separator: "\n")
    }

    static func rowsWithText(_ text: String) -> Int {
        text.components(separatedBy: "\n").count { !$0.allSatisfy(\.isWhitespace) }
    }

    private static func read(_ address: String, _ exitText: (String) async throws -> String) async throws(ZenFailure)
        -> String
    {
        do {
            return try await exitText(address)
        } catch {
            throw MachineServer.failure(error)
        }
    }

    private static func paneReason(_ word: String) -> WaitReason {
        switch word {
        case "exit": .exited
        case "output": .output
        case "timeout": .timeout
        case "message": .message
        default: .stopped
        }
    }

    private static func childReason(_ word: String) -> WaitReason? {
        switch word {
        case "exit": .exited
        case "status": .stopped
        default: nil
        }
    }

    // `any` answers with the news of the child that had it, `all` once every child stopped.
    private static func childrenReason(_ word: String, _ mode: WaitChildren, _ children: [WaitResult.Child])
        -> WaitReason
    {
        switch word {
        case "message": return .message
        case "timeout": return .timeout
        default:
            if children.isEmpty { return .noChildren }
            return mode == .any ? children.compactMap(\.reason).first ?? .stopped : .stopped
        }
    }
}
