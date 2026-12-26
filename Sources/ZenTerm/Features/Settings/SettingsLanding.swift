// The Settings section a config problem or a command opens on.
enum SettingsLanding: Equatable {
    case top, tools, workspaces, terminal, appearance, general, agents, shortcuts, machines, support

    init(_ scope: ConfigDiagnostic.Scope) {
        switch scope {
        case .keybind, .keybindLine: self = .shortcuts
        case .toolFloat, .toolFloatField: self = .tools
        case .setting(let key): self.init(settingKey: key)
        }
    }

    init(settingKey key: String) {
        self = SettingsRowIndex.landing(forSettingKey: key) ?? .top
    }

    var navSymbol: String {
        switch self {
        case .top, .appearance: return "paintpalette"
        case .general: return "gearshape"
        case .agents: return "person.2"
        case .terminal: return "terminal"
        case .shortcuts: return "keyboard"
        case .machines: return "desktopcomputer"
        case .support: return "questionmark.circle"
        case .workspaces: return "folder"
        case .tools: return "wrench.and.screwdriver"
        }
    }

    var navTitle: String? {
        switch self {
        case .top: return nil
        case .tools: return "Tools"
        case .workspaces: return "Workspaces"
        case .terminal: return "Terminal"
        case .appearance: return "Appearance"
        case .general: return "General"
        case .agents: return "Agents"
        case .shortcuts: return "Shortcuts"
        case .machines: return "Machines"
        case .support: return "Support"
        }
    }
}

enum SettingsRowIndex {
    static let pages: [(SettingsLanding, [SettingsRowDescription])] = [
        (.appearance, SettingsAppearanceSection.rowDescriptions),
        (.general, SettingsGeneralSection.rowDescriptions),
        (.agents, SettingsAgentsSection.rowDescriptions),
        (.terminal, SettingsTerminalSection.rowDescriptions),
        (.shortcuts, SettingsKeybindsSection.rowDescriptions),
        (.machines, SettingsMachinesSection.rowDescriptions),
        (.workspaces, SettingsWorkspacesSection.rowDescriptions),
        (.tools, SettingsToolsSection.rowDescriptions),
        (.support, SettingsSupportSection.rowDescriptions),
    ]

    static let rows: [SettingsRowDescription] = pages.flatMap(\.1)

    static func landing(forSettingKey key: String) -> SettingsLanding? {
        pages.first { _, rows in rows.contains { $0.settingKey == key } }?.0
    }

    static func landing(for row: SettingsRowDescription) -> SettingsLanding {
        pages.first { $0.1.contains(row) }?.0 ?? .top
    }
}

enum SettingsResetPrompt {
    static func forPage(_ page: SettingsLanding, groups: [String]) -> ConfirmPrompt {
        let title = page.navTitle ?? "Settings"
        let groupList = groups.joined(separator: ", ")
        return ConfirmPrompt(
            title: "Reset \(title) Settings",
            body: .message("This resets \(groupList) to their defaults. Other pages stay as they are."),
            cancelLabel: "Cancel", confirmLabel: "Reset")
    }
}
