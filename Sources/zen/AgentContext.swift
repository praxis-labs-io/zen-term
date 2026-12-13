import ArgumentParser

// What an agent's session start hook tells it: the pane it runs in, its machine, and as a helper, how to reach its
// parent.
struct AgentContext: Equatable {
    enum Agent: String, CaseIterable, ExpressibleByArgument {
        case claude, codex, pi, agy
    }

    struct Helper: Equatable {
        let name: String?
        let parent: String
    }

    let pane: String
    let paneIsZenPane: Bool
    let machine: String?
    let helper: Helper?

    // A parent address goes into a command the agent runs, so one that isn't a plain address is left out.
    init(pane: String, paneIsZenPane: Bool, machine: String?, name: String?, parent: String?) {
        self.pane = pane
        self.paneIsZenPane = paneIsZenPane
        self.machine = machine.map(Self.quotable)
        helper = parent.flatMap { parent in
            Self.isAddress(parent) ? Helper(name: name.map(Self.quotable), parent: parent) : nil
        }
    }

    func text(for agent: Agent?) -> String {
        let named = paneIsZenPane ? "ZenTerm pane \(pane) (`$ZEN_PANE`)" : "ZenTerm pane \(pane)"
        let machine = machine.map { ", on the machine `\($0)`" } ?? ""
        let skill =
            switch agent {
            case .claude: "the /zen skill"
            case .codex: "the `$zen` skill"
            default: "the `zen` skill"
            }
        return """
            This session runs in \(named), the user's terminal\(machine). The `zen` CLI controls it.\(helperLines(agent))

            Your first action after the user's first prompt: load \(skill), then run `zen list --pretty` to see what \
            is already running before you start anything.

            Show work that reads better formatted than as chat text, such as a spec, a diagram, worked examples \
            or a page you are building, in a web pane beside you: `zen pane open <file or URL> --split right`. \
            Keep ordinary replies in chat.
            """
    }

    private func helperLines(_ agent: Agent?) -> String {
        guard let helper else { return "" }
        let who = helper.name.map { "`\($0)`" } ?? "pane \(pane)"
        let ask =
            switch agent {
            case .claude: "AskUserQuestion"
            case .agy: "ask_question"
            default: "a user question tool"
            }
        let typing = agent == .claude ? ", or, in Claude Code, stops typing for 60 seconds" : ""
        return """

            You are helper \(who), started by pane \(helper.parent). When done or stuck, report with \
            `zen pane send --pane \(helper.parent) --enter "<result>"`, then stop. Put a question about your task to \
            pane \(helper.parent) the same way, not \(ask), then end your turn: the answer arrives as your next \
            message. A send that prints `{"queued":true}` arrives on its own once the user sends or clears their \
            text\(typing); don't send it again.
            """
    }

    static func isZenPane(token: Int?, environment: [String: String]) -> Bool {
        guard let token, let zenPane = environment["ZEN_PANE"] else { return false }
        return String(token) == zenPane
    }

    private static func quotable(_ text: String) -> String {
        text.replacingOccurrences(of: "`", with: "'").replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }

    private static func isAddress(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "/._-".contains($0)) }
    }
}
