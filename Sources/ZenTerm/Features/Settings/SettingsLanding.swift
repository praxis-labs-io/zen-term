// The Settings section a config problem or a command opens on.
enum SettingsLanding {
    case top, tools, workspaces, terminal, appearance, general, agents, shortcuts, machines, support

    init(_ scope: ConfigDiagnostic.Scope) {
        switch scope {
        case .keybind, .keybindLine: self = .shortcuts
        case .toolFloat, .toolFloatField: self = .tools
        case .setting(let key): self.init(settingKey: key)
        }
    }

    // Mirrors the keys each `SettingsFormSection` registers in `populate()`.
    init(settingKey key: String) {
        switch key {
        case "font-family", "font-size", "font-thicken", "cursor-style", "cursor-style-blink",
            "cursor-thickness", "cursor-shader", "background-alpha", "macos-option-as-alt",
            "scroll-multiplier", "shell", "shell-args", "tab-inherit-cwd":
            self = .terminal
        case "theme", "accent-color", "window-chrome", "backdrop-alpha", "pane-gap",
            "bottom-drawer-fraction", "right-drawer-fraction", "drawer-resize-step", "max-drawer-fraction",
            "reduce-motion", "hide-toolbar-buttons", "icon-style":
            self = .appearance
        case "agents", "agent-processes", "agent-notifications":
            self = .agents
        case "attention-toast", "completion-toast", "toast-duration",
            "keep-awake-display", "keep-awake-battery-stop", "keep-awake-grace", "automatic-update-checks",
            "menu-bar-with-windows":
            self = .general
        default:
            self = .top
        }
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
