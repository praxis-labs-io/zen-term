import ArgumentParser
import ControlProtocol

// What an agent's session start hook tells it: the pane it runs in, its machine, and as a helper, how to reach its
// parent.
struct AgentContext: Equatable {
    enum Agent: String, CaseIterable, ExpressibleByArgument {
        case claude, pi, agy
    }

    struct Helper: Equatable {
        let name: String?
        let parent: String
    }

    let pane: String
    let machine: String?
    let helper: Helper?
    let typed: LastTyped?

    private init(pane: String, machine: String?, helper: Helper?, typed: LastTyped?) {
        self.pane = pane
        self.machine = machine
        self.helper = helper
        self.typed = typed
    }

    // A parent address goes into a command the agent runs, so one that isn't a plain address is left out.
    init(pane: ListResult.Pane, machine: String?, parentAddressResolves: (String) -> Bool) {
        self.pane = pane.argument
        self.machine = machine.map(Self.quotable)
        typed = pane.lastTyped.map { LastTyped(machine: $0.machine.map(Self.quotable), secondsAgo: $0.secondsAgo) }
        let address = pane.parentAddress.flatMap { address in
            pane.parent == nil || parentAddressResolves(address) ? address : nil
        }
        helper = (address ?? pane.parent.map(String.init)).flatMap { parent in
            Self.isAddress(parent) ? Helper(name: pane.name.map(Self.quotable), parent: parent) : nil
        }
    }

    func text(for agent: Agent?, native: Bool = false) -> String {
        native ? nativeText(for: agent) : sessionText(for: agent)
    }

    // For an extension that loads the skill text itself. A name another program chose could read as an instruction
    // there, so it carries addresses alone.
    private func nativeText(for agent: Agent?) -> String {
        let context = AgentContext(
            pane: pane, machine: nil, helper: helper.map { Helper(name: nil, parent: $0.parent) }, typed: nil)
        return "This session runs in ZenTerm pane \(pane), the user's terminal. The `zen` CLI controls it."
            + context.helperLines(agent) + "\n\n" + (helper == nil ? Self.rootPiWaits : Self.facts(for: agent ?? .pi))
    }

    private static let rootPiWaits = """
        When `zen_watch` is active, start ordinary commands and helpers with `zen pane run` without `--wait`. \
        Finish other work, tell the user what is pending and end your turn. ZenTerm sends exits and helper \
        updates as messages. Resume from them; do not also run `zen wait`. For sign-in use `zen_watch` with \
        the page token and callback path, then end your turn. For `window.zen.send`, ask for the click and \
        end your turn without a watch.
        Bash waits hold your turn. Use them when `zen_watch` is unavailable or you need launch-time output \
        or full logs: run `zen pane run --wait` at launch. Never restart a command to collect its output.
        """

    private func sessionText(for agent: Agent?) -> String {
        let machine = machine.map { ", on the machine `\($0)`" } ?? ""
        let skill = agent == .claude ? "the /zen skill" : "the `zen` skill"
        let list = agent == .agy ? "`zen list --pretty` with `BypassSandbox: true`" : "`zen list --pretty`"
        return """
            This session runs in ZenTerm pane \(pane), the user's terminal\(machine). The `zen` CLI controls it.\(typedLine)\(helperLines(agent))

            Your first action after the user's first prompt: load \(skill), then run \(list) to see what \
            is already running before you start anything.

            Show work that reads better formatted than as chat text in a page: \
            `zen pane open <file or URL> --drawer right` when free for specs, trackers and notes, or \
            `--split right` for live previews and examples. Keep ordinary replies in chat.
            """ + (agent == .pi ? "" : "\n\n" + Self.facts(for: agent))
    }

    private static func facts(for agent: Agent?) -> String {
        switch agent {
        case .claude:
            """
            Run every `zen wait` and `zen pane run --wait` in your Bash tool's background mode: you are notified when \
            it answers. Run nothing else there, since your session reads as working until it ends. Use `zen worktree` \
            instead of EnterWorktree.
            """
        case .agy:
            """
            Run `zen` with `BypassSandbox: true`, since it talks to local sockets outside your sandbox. Pass \
            `WaitMsBeforeAsync: 1500` for `zen wait` and any `zen` command with `--wait`, such as \
            `zen pane run --wait` and `zen pane send --wait`. That moves them to the background, and you are \
            notified when they answer. Pass `WaitMsBeforeAsync: 10000` for the rest. Leave nothing else in the \
            background. If another call goes async, collect its result before you retry. Start an Antigravity helper \
            with `-- zen agy`. A workspace trust prompt is the user's: ask with `ask_question`, and leave their \
            `trustedWorkspaces` settings to them.
            """
        case .pi:
            """
            Your bash tool has no background mode, so a `zen wait` holds your turn until it answers. Do your other \
            work first, then tell the user what you wait for. Wait this way for helpers, commands and a sign-in \
            page's `--url`. For a page that calls `window.zen.send`, start no wait: ask the user to click, then end \
            your turn. The click arrives as your next message.
            """
        case nil:
            """
            If your shell tool can run a command in the background and notify you when it ends, run `zen wait` and \
            `zen pane run --wait` there, and nothing else. If it can't, a wait holds your turn until it answers, so \
            do your other work first. For a page that calls `window.zen.send`, ask the user to click, then wait on the \
            page the same way.
            """
        }
    }

    private var typedLine: String {
        guard let typed else { return "" }
        let ago = Self.ago(typed.secondsAgo)
        guard let machine = typed.machine else {
            return " The person last typed into this pane \(ago), from \(MachineSwitch.unnamed)."
                + " Ask which machine it is before you open a page or give steps."
        }
        return " The person last typed into this pane from the machine `\(machine)`, \(ago)."
    }

    static func ago(_ seconds: Int) -> String {
        let (count, unit) =
            switch seconds {
            case ..<60: (0, "")
            case ..<3600: (seconds / 60, "minute")
            case ..<86400: (seconds / 3600, "hour")
            default: (seconds / 86400, "day")
            }
        guard count > 0 else { return "under a minute ago" }
        return "\(count) \(unit)\(count == 1 ? "" : "s") ago"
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

    static func quotable(_ text: String) -> String {
        text.replacingOccurrences(of: "`", with: "'").replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }

    private static func isAddress(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "/._-".contains($0)) }
    }
}
