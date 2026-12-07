// The Settings section a config problem or a command opens on.
enum SettingsLanding {
    case top, tools, workspaces, terminal, appearance, general, shortcuts, sshHosts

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
        case "theme", "accent-color", "window-chrome", "backdrop-alpha", "window-gutter", "pane-gap",
            "bottom-drawer-fraction", "right-drawer-fraction", "drawer-resize-step", "max-drawer-fraction",
            "reduce-motion", "hide-toolbar-buttons":
            self = .appearance
        case "agents", "agent-notifications", "attention-toast", "completion-toast", "toast-duration",
            "keep-awake-display", "keep-awake-battery-stop", "keep-awake-grace", "automatic-update-checks",
            "menu-bar-with-windows":
            self = .general
        case "ssh-host":
            self = .sshHosts
        default:
            self = .top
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
        case .shortcuts: return "Shortcuts"
        case .sshHosts: return "Remote Hosts"
        }
    }
}
