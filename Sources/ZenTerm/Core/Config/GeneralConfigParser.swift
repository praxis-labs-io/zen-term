import AppLog
import CoreGraphics
import Foundation
import TerminalKit

enum GeneralConfigParser {
    @MainActor
    static func parse(_ text: String, fallback: GeneralConfig) -> GeneralConfig {
        var config = fallback
        var floats: [ToolFloat] = []
        var floatLineIndex = 0
        var keybinds: [KeybindParser.Line] = []
        var sshHosts: [SSHHostEntry] = []
        var diagnostics: [ConfigDiagnostic] = []

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = ConfigText.stripComment(String(rawLine)).trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, let equals = line.firstIndex(of: "=") else {
                continue
            }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces))

            switch key {
            case "theme":
                if !value.isEmpty { config.themeName = value }
            case "accent-color":
                if let slot = parseAccentSlot(value, &diagnostics) { config.accentColor = slot }
            case "font-family":
                if !value.isEmpty { config.fontName = value }
            case "font-size":
                if let n = parseDouble(value, key, &diagnostics) {
                    config.fontSize = CGFloat(
                        clamp(
                            n, Double(SessionFontSize.range.lowerBound),
                            Double(SessionFontSize.range.upperBound), key, &diagnostics))
                }
            case "cursor-style":
                if let style = parseCursorStyle(value, &diagnostics) { config.cursorStyle = style }
            case "cursor-style-blink":
                if let b = parseBool(value, key, &diagnostics) { config.cursorBlink = b }
            case "cursor-thickness":
                if let n = parseDouble(value, key, &diagnostics) {
                    config.cursorThickness = Int(clamp(n, 1, 12, key, &diagnostics))
                }
            case "macos-option-as-alt":
                if let b = parseBool(value, key, &diagnostics) { config.optionAsAlt = b }
            case "font-thicken":
                if let b = parseBool(value, key, &diagnostics) { config.fontThicken = b }
            case "scroll-multiplier":
                if let n = parseDouble(value, key, &diagnostics) {
                    config.scrollMultiplier = clamp(n, 0.1, 10, key, &diagnostics)
                }
            case "cursor-shader":
                if !value.isEmpty { config.cursorShader = value }
            case "background-alpha":
                if let n = parseDouble(value, key, &diagnostics) {
                    config.backgroundAlpha = clamp(n, 0, 1, key, &diagnostics)
                }
            case "window-chrome":
                if let b = parseBool(value, key, &diagnostics) { config.windowChrome = b }
            case "pane-headers":
                if let b = parseBool(value, key, &diagnostics) { config.paneHeaders = b }
            case "backdrop-alpha":
                if let n = parseDouble(value, key, &diagnostics) {
                    config.backdropAlpha = CGFloat(clamp(n, 0, 1, key, &diagnostics))
                }
            case "window-gutter":
                if let n = parseDouble(value, key, &diagnostics) {
                    config.windowGutter = CGFloat(clamp(n, 0, 64, key, &diagnostics))
                }
            case "pane-gap":
                if let n = parseDouble(value, key, &diagnostics) {
                    config.panelGap = CGFloat(clamp(n, 0, 64, key, &diagnostics))
                }
            case "bottom-drawer-fraction":
                if let n = parseDouble(value, key, &diagnostics) {
                    config.bottomDrawerFraction = CGFloat(clamp(n, 0.1, 0.9, key, &diagnostics))
                }
            case "right-drawer-fraction":
                if let n = parseDouble(value, key, &diagnostics) {
                    config.rightDrawerFraction = CGFloat(clamp(n, 0.1, 0.9, key, &diagnostics))
                }
            case "drawer-resize-step":
                if let n = parseDouble(value, key, &diagnostics) {
                    config.drawerResizeStep = CGFloat(clamp(n, 4, 400, key, &diagnostics))
                }
            case "max-drawer-fraction":
                if let n = parseDouble(value, key, &diagnostics) {
                    config.maxDrawerFraction = CGFloat(clamp(n, 0.3, 0.95, key, &diagnostics))
                }
            case "hide-toolbar-buttons":
                config.hiddenToolbarButtons = parseHiddenToolbarButtons(value, &diagnostics)
            case "reduce-motion":
                if let r = parseReduceMotion(value, &diagnostics) { config.reduceMotion = r }
            case "agent-notifications":
                if let b = parseBool(value, key, &diagnostics) { config.agentNotifications = b }
            case "attention-toast":
                if let t = parseToastDismissal(value, key, &diagnostics) { config.attentionToast = t }
            case "completion-toast":
                if let t = parseToastDismissal(value, key, &diagnostics) { config.completionToast = t }
            case "toast-duration":
                if let n = parseDouble(value, key, &diagnostics) {
                    config.toastDuration = clamp(n, 1, 60, key, &diagnostics)
                }
            case "keep-awake-display":
                if let b = parseBool(value, key, &diagnostics) { config.keepAwakeDisplay = b }
            case "keep-awake-battery-stop":
                if let stop = parseBatteryStop(value, &diagnostics) { config.keepAwakeBatteryStop = stop }
            case "keep-awake-grace":
                if let n = parseDouble(value, key, &diagnostics) {
                    config.keepAwakeGrace = clamp(n.rounded(), 0, 600, key, &diagnostics)
                }
            case "automatic-update-checks":
                if let b = parseBool(value, key, &diagnostics) { config.automaticUpdateChecks = b }
            case "debug":
                if let b = parseBool(value, key, &diagnostics) { config.debug = b }
            case "shell":
                if !value.isEmpty { config.shell = value }
            case "shell-args":
                config.shellArgs = value.split(whereSeparator: \.isWhitespace).map(String.init)
            case "term":
                if let term = parseTerm(value, &diagnostics) { config.term = term }
            case "tab-inherit-cwd":
                if let b = parseBool(value, key, &diagnostics) { config.tabInheritCWD = b }
            case "session-persistence":
                if let b = parseBool(value, key, &diagnostics) { config.sessionPersistence = b }
            case "ai":
                if !value.isEmpty { config.ai = value }
            case "agents":
                config.agents = parseAgents(value)
            case SSHHostsWriter.key:
                if let host = parseSSHHost(value, &diagnostics),
                    !sshHosts.contains(where: { $0.alias == host.alias })
                {
                    sshHosts.append(host)
                }
            case "float":
                let (float, floatDiagnostics) = ToolFloatParser.parseLine(value, fallbackOrder: floatLineIndex)
                if let float, ToolFloat.isBuiltIn(float.id) {
                    Log.warning(
                        "GeneralConfig: float `\(float.id)` uses a reserved name: ignored",
                        category: .keybinds)
                    diagnostics.append(
                        ConfigDiagnostic(
                            scope: .toolFloat(label: float.title),
                            problem: .floatReservedID(float.id)))
                } else if let float {
                    floats.removeAll { $0.id == float.id }
                    floats.append(float)
                }
                diagnostics.append(contentsOf: floatDiagnostics)
                floatLineIndex += 1
            case "keybind":
                if let line = KeybindParser.parse(value) {
                    keybinds.append(line)
                } else {
                    warnUnparseableKeybind(value, &diagnostics)
                }
            default:
                continue
            }
        }

        config.sshHosts = sshHosts
        let ordered = sortedByOrder(floats)
        config.floats = ordered
        let assembled = KeymapAssembler.assemble(floats: ordered, keybinds: keybinds)
        config.keymap = assembled.map
        config.unboundActions = assembled.unbound
        config.configDiagnostics = diagnostics + assembled.diagnostics
        return config
    }

    /// Line order breaks ties explicitly: Swift's sort isn't stable.
    private static func sortedByOrder(_ floats: [ToolFloat]) -> [ToolFloat] {
        floats.enumerated()
            .sorted { ($0.element.order, $0.offset) < ($1.element.order, $1.offset) }
            .map(\.element)
    }

    private static func warnUnparseableKeybind(_ value: String, _ diagnostics: inout [ConfigDiagnostic]) {
        let equals = value.firstIndex(of: "=")
        let action = (equals.map { value[..<$0] } ?? Substring(value))
            .trimmingCharacters(in: .whitespaces)
        let bound = equals.map {
            value[value.index(after: $0)...].trimmingCharacters(in: .whitespaces)
        }
        let chord = bound.flatMap { $0.isEmpty ? nil : $0 } ?? "cmd+g"
        switch action {
        case "toggle_lazygit":
            Log.warning(
                "GeneralConfig: `toggle_lazygit` was removed — lazygit is a regular tool float now; "
                    + "replace this keybind with: float = command:\"lazygit\" "
                    + "key:\(chord) git:true persist:dir icon:git title:\"Open Lazygit\" "
                    + "height:0.78 — ignored",
                category: .config)
        case "diff_viewer":
            Log.warning(
                "GeneralConfig: `diff_viewer` was removed — reviewing is a tool float now; "
                    + "replace this keybind with: float = title:Review command:\"zen-review\" "
                    + "key:\(chord) git:true persist:dir icon:checklist — ignored",
                category: .config)
        default:
            Log.warning("GeneralConfig: unparseable keybind line `\(value)` — ignored", category: .keybinds)
            diagnostics.append(ConfigDiagnostic(scope: .keybindLine, problem: .unparseableLine(value)))
        }
    }

    private static func parseTerm(_ value: String, _ diagnostics: inout [ConfigDiagnostic]) -> String? {
        guard !value.isEmpty else { return nil }
        guard isTerminalName(value) else {
            Log.warning(
                "GeneralConfig: `term` expected a terminal name, got `\(value)` — using default",
                category: .config)
            diagnostics.append(invalid("term", got: value, expected: "a terminal name"))
            return nil
        }
        return value
    }

    private static func isTerminalName(_ value: String) -> Bool {
        let letters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        let rest = letters.union(CharacterSet(charactersIn: "+_.-"))
        guard let first = value.unicodeScalars.first, letters.contains(first) else { return false }
        return value.unicodeScalars.allSatisfy { rest.contains($0) }
    }

    private static func parseBool(
        _ value: String, _ key: String, _ diagnostics: inout [ConfigDiagnostic]
    ) -> Bool? {
        switch value.lowercased() {
        case "true": return true
        case "false": return false
        default:
            Log.warning(
                "GeneralConfig: `\(key)` expected true/false, got `\(value)` — using default",
                category: .config)
            diagnostics.append(invalid(key, got: value, expected: "true or false"))
            return nil
        }
    }

    /// Rejects `nan` and `inf`, which `Double(_:)` accepts but which trap in `Int(_:)`.
    private static func parseDouble(
        _ value: String, _ key: String, _ diagnostics: inout [ConfigDiagnostic]
    ) -> Double? {
        guard let n = Double(value), n.isFinite else {
            Log.warning(
                "GeneralConfig: `\(key)` expected a finite number, got `\(value)` — using default",
                category: .config)
            diagnostics.append(invalid(key, got: value, expected: "a number"))
            return nil
        }
        return n
    }

    private static func parseCursorStyle(
        _ value: String, _ diagnostics: inout [ConfigDiagnostic]
    ) -> TerminalBehavior.CursorStyle? {
        switch value.lowercased() {
        case "block": return .block
        case "bar": return .bar
        case "underline": return .underline
        default:
            Log.warning(
                "GeneralConfig: `cursor-style` expected block/bar/underline, got `\(value)` — using default",
                category: .config)
            diagnostics.append(invalid("cursor-style", got: value, expected: "block, bar, or underline"))
            return nil
        }
    }

    private static func parseAccentSlot(
        _ value: String, _ diagnostics: inout [ConfigDiagnostic]
    ) -> AccentSlot? {
        if let slot = AccentSlot(rawValue: value.lowercased()) { return slot }
        let expected = AccentSlot.allCases.map(\.rawValue).joined(separator: ", ")
        Log.warning(
            "GeneralConfig: `accent-color` got `\(value)` — using default",
            category: .config)
        diagnostics.append(invalid("accent-color", got: value, expected: expected))
        return nil
    }

    /// Slugs for buttons since removed, dropped without a diagnostic because the line already holds.
    private static let retiredToolbarSlugs: Set<String> = ["diff-viewer", "split-h", "split-v", "focus-mode"]

    private static func parseHiddenToolbarButtons(
        _ value: String, _ diagnostics: inout [ConfigDiagnostic]
    ) -> Set<ToolbarButton> {
        var hidden: Set<ToolbarButton> = []
        for raw in value.split(separator: ",") {
            let slug = raw.trimmingCharacters(in: .whitespaces).lowercased()
            guard !slug.isEmpty else { continue }
            guard let button = ToolbarButton(rawValue: slug) else {
                guard !Self.retiredToolbarSlugs.contains(slug) else { continue }
                let expected = ToolbarButton.allCases.map(\.rawValue).joined(separator: ", ")
                Log.warning(
                    "GeneralConfig: `hide-toolbar-buttons` got unknown button `\(slug)` — ignored",
                    category: .config)
                diagnostics.append(
                    ConfigDiagnostic(
                        scope: .setting(key: "hide-toolbar-buttons"),
                        problem: .ignoredListItem(got: slug, expected: expected)))
                continue
            }
            hidden.insert(button)
        }
        return hidden
    }

    private static func parseAgents(_ value: String) -> [String] {
        var agents: [String] = []
        for entry in value.split(whereSeparator: { $0 == "," || $0.isWhitespace }) {
            guard let program = AgentRoster.program(of: String(entry))?.lowercased(), !agents.contains(program)
            else { continue }
            agents.append(program)
        }
        return agents
    }

    private static func parseSSHHost(_ value: String, _ diagnostics: inout [ConfigDiagnostic]) -> SSHHostEntry? {
        guard let host = SSHHostEntry(configValue: value) else {
            Log.warning("GeneralConfig: unreadable `ssh-host` line `\(value)`: ignored", category: .config)
            diagnostics.append(invalid("ssh-host", got: value, expected: "host, or host: name"))
            return nil
        }
        return host
    }

    private static func parseReduceMotion(
        _ value: String, _ diagnostics: inout [ConfigDiagnostic]
    ) -> GeneralConfig.ReduceMotion? {
        switch value.lowercased() {
        case "system": return .system
        case "on": return .on
        case "off": return .off
        default:
            Log.warning(
                "GeneralConfig: `reduce-motion` expected system/on/off, got `\(value)` — using default",
                category: .config)
            diagnostics.append(invalid("reduce-motion", got: value, expected: "system, on, or off"))
            return nil
        }
    }

    private static func parseToastDismissal(
        _ value: String, _ key: String, _ diagnostics: inout [ConfigDiagnostic]
    ) -> GeneralConfig.ToastDismissal? {
        switch value.lowercased() {
        case "off": return .off
        case "sticky": return .sticky
        case "auto": return .auto
        default:
            Log.warning(
                "GeneralConfig: `\(key)` expected off/sticky/auto, got `\(value)` — using default",
                category: .config)
            diagnostics.append(invalid(key, got: value, expected: "off, sticky, or auto"))
            return nil
        }
    }

    private static func parseBatteryStop(_ value: String, _ diagnostics: inout [ConfigDiagnostic]) -> Int?? {
        let token = value.lowercased()
        if token == "never" { return .some(nil) }
        if let n = Int(token), GeneralConfig.keepAwakeBatteryStops.contains(n) { return .some(n) }
        Log.warning(
            "GeneralConfig: `keep-awake-battery-stop` expected never/5/10/20, got `\(value)` — using default",
            category: .config)
        diagnostics.append(invalid("keep-awake-battery-stop", got: value, expected: "never, 5, 10, or 20"))
        return nil
    }

    private static func clamp(
        _ value: Double, _ lower: Double, _ upper: Double, _ key: String,
        _ diagnostics: inout [ConfigDiagnostic]
    ) -> Double {
        let clamped = min(max(value, lower), upper)
        if clamped != value {
            Log.warning(
                "GeneralConfig: `\(key)` \(value) out of range [\(lower), \(upper)] — clamped to \(clamped)",
                category: .config)
            diagnostics.append(
                ConfigDiagnostic(
                    scope: .setting(key: key),
                    problem: .clamped(value: numberText(value), to: numberText(clamped))))
        }
        return clamped
    }

    private static func invalid(_ key: String, got: String, expected: String) -> ConfigDiagnostic {
        ConfigDiagnostic(scope: .setting(key: key), problem: .invalidValue(got: got, expected: expected))
    }

    private static func numberText(_ value: Double) -> String { String(format: "%g", value) }
}
