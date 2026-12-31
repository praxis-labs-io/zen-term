import AppKit
import ZenTermCore

// A step's left card: what it teaches, and the shortcut that goes with it.
struct StepIdea {
    let icon: String
    let title: String
    let text: String
    var shortcut: StepShortcut?
}

struct StepShortcut: CaseIterable, Equatable {
    static let switchWorkspace = StepShortcut(chord: .command(.toggleWorkspacePicker), does: "Switch workspace")
    static let nextMachine = StepShortcut(chord: .command(.nextMachine), does: "Next machine")
    static let findCommand = StepShortcut(chord: .command(.toggleCommandPalette), does: "Find any command")
    static let nextAgent = StepShortcut(chord: .command(.nextWaitingAgent), does: "Go to the agent that needs you")
    static let allCases = [switchWorkspace, nextMachine, findCommand, nextAgent]

    let chord: KeyAction
    let does: String

    // Nil when the keymap binds nothing to it, and then the step leaves it out.
    var keys: String? {
        let shortcut = CommandCatalog.spec(for: chord).shortcut
        return shortcut.isEmpty ? nil : shortcut
    }
}
