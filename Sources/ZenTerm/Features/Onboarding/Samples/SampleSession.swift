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
            case openDrawer, split
        }

        let delay: TimeInterval
        var pane = 0
        let action: Action
    }

    let isSplit: Bool
    private(set) var terminals: [SampleTerminal]
    private var steps: ArraySlice<Step>

    init(_ terminals: [SampleTerminal], steps: [Step] = []) {
        isSplit = steps.contains { if case .split = $0.action { true } else { false } }
        self.terminals = terminals
        self.steps = steps.flatMap { Self.keystrokes($0) }[...]
    }

    var nextDelay: TimeInterval? { steps.first?.delay }
    var expandsNext: Bool {
        switch steps.first?.action {
        case .openDrawer, .split: true
        default: false
        }
    }

    var isExpanded: Bool {
        !steps.contains {
            switch $0.action {
            case .openDrawer, .split: true
            default: false
            }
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
        case .openDrawer, .split: break
        }
    }

    mutating func finish() { while !steps.isEmpty { advance() } }

    private static func keystrokes(_ step: Step) -> [Step] {
        guard case .type(let text) = step.action else { return [step] }
        let rhythm = [0.8, 1, 0.64, 0.9, 1.15, 0.72, 1.3]
        return text.enumerated().map { index, key in
            let beat = key.isWhitespace ? 2.2 : rhythm[index % rhythm.count]
            return Step(
                delay: index == 0 ? step.delay : Motion.Sample.keystroke * beat,
                pane: step.pane, action: .type(String(key)))
        }
    }
}
