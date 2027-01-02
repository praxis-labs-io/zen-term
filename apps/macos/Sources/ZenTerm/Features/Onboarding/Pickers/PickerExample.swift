import ZenTermCore

enum PickerExample: CaseIterable {
    case workspaces, commands, agents

    var title: String {
        switch self {
        case .workspaces: "Workspaces"
        case .commands: "Commands"
        case .agents: "Agents"
        }
    }

    // Empty when the keymap binds nothing to the picker.
    var shortcut: String {
        let chord: KeyAction =
            switch self {
            case .workspaces: .command(.toggleWorkspacePicker)
            case .commands: .command(.toggleCommandPalette)
            case .agents: .command(.toggleAgentPicker)
            }
        return CommandCatalog.spec(for: chord).shortcut
    }
}
