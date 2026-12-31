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
        let chord: ReservedChord =
            switch self {
            case .workspaces: .toggleRepoPicker
            case .commands: .toggleCommandPalette
            case .agents: .toggleAgentPicker
            }
        return CommandCatalog.spec(for: chord).shortcut
    }
}
