import Foundation

// One tab's terminals and what is still to happen in them, on one timeline so the panes agree.
// The fixture keeps it, so a tab left and shown again goes on from where it was.
struct SampleSession {
    struct Step {
        enum Action {
            case type(String)
            case submit
            case add(SampleTerminal.Block)
            case write([SampleTerminal.Line])
            // The program ended, and the shell asks for the next command.
            case prompt
            // The second terminal comes up under the first.
            case openDrawer
        }

        let delay: TimeInterval
        var pane = 0
        let action: Action
    }

    private(set) var terminals: [SampleTerminal]
    private var steps: ArraySlice<Step>

    init(_ terminals: [SampleTerminal], steps: [Step] = []) {
        self.terminals = terminals
        self.steps = steps.flatMap { Self.keystrokes($0) }[...]
    }

    var nextDelay: TimeInterval? { steps.first?.delay }
    var isDrawerOpen: Bool {
        !steps.contains {
            if case .openDrawer = $0.action { true } else { false }
        }
    }
    var remaining: TimeInterval { steps.map(\.delay).reduce(0, +) }

    mutating func advance() {
        guard let step = steps.popFirst() else { return }
        switch step.action {
        case .type(let text): terminals[step.pane].input = (terminals[step.pane].input ?? "") + text
        case .submit: terminals[step.pane].submit()
        case .add(let block): terminals[step.pane].add(block)
        case .write(let lines): terminals[step.pane].write(lines)
        case .prompt: terminals[step.pane].input = ""
        case .openDrawer: break
        }
    }

    mutating func finish() { while !steps.isEmpty { advance() } }

    private static func keystrokes(_ step: Step) -> [Step] {
        guard case .type(let text) = step.action else { return [step] }
        return text.enumerated().map { index, key in
            Step(
                delay: index == 0 ? step.delay : Motion.Sample.keystroke, pane: step.pane, action: .type(String(key)))
        }
    }
}
