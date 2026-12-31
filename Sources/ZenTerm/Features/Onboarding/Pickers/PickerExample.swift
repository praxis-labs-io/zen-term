import ZenTermCore

enum PickerExample: CaseIterable {
    case commands, workspaces, agents

    var title: String {
        switch self {
        case .workspaces: "Workspaces"
        case .agents: "Agents"
        case .commands: "Commands"
        }
    }

    var explanation: String {
        switch self {
        case .workspaces: "Open a workspace or switch to one."
        case .agents: "Go to an agent that needs you."
        case .commands: "Find an action without knowing its shortcut."
        }
    }

    // Empty when the keymap binds nothing to the picker.
    var shortcut: String {
        let chord: KeyAction =
            switch self {
            case .workspaces: .command(.toggleWorkspacePicker)
            case .agents: .command(.toggleAgentPicker)
            case .commands: .command(.toggleCommandPalette)
            }
        return CommandCatalog.spec(for: chord).shortcut
    }
}
