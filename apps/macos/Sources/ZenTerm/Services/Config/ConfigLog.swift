import AppLog
import ZenTermCore

// The log's record of each config line the core did not take as written.
enum ConfigLog {
    static func write(_ parsed: ParsedConfig) {
        for diagnostic in parsed.diagnostics { write(diagnostic.problem, of: diagnostic.key) }
        for retired in parsed.retiredKeybinds { write(retired) }
    }

    private static func write(_ problem: ConfigProblem, of key: String) {
        switch problem {
        case .invalidValue(let value, let expected):
            Log.warning(
                "GeneralConfig: `\(key)` expected \(expected), got `\(value)`, using default", category: .config)
        case .ignoredListItem(let item, let expected):
            Log.warning("GeneralConfig: `\(key)` expected \(expected), got `\(item)`: ignored", category: .config)
        case .clamped(let value, let clamped):
            let (lower, upper) = (ConfigRange.of(key).lowerBound, ConfigRange.of(key).upperBound)
            Log.warning(
                "GeneralConfig: `\(key)` \(value) out of range [\(lower), \(upper)] — clamped to \(clamped)",
                category: .config)
        case .unparseableKeybind(let value):
            Log.warning("GeneralConfig: unparseable keybind line `\(value)` — ignored", category: .keybinds)
        case .floatDropped(let drop): ToolFloatConfig.log(drop)
        case .floatReserved(let id, _):
            Log.warning("GeneralConfig: float `\(id)` uses a reserved name: ignored", category: .keybinds)
        case .floatField(let id, _, let problem): ToolFloatConfig.log(problem, of: id)
        }
    }

    private static func write(_ retired: RetiredKeybind) {
        let chord = retired.chord ?? "cmd+g"
        switch retired.action {
        case .toggleLazygit:
            Log.warning(
                "GeneralConfig: `toggle_lazygit` was removed — lazygit is a regular tool float now; "
                    + "replace this keybind with: float = command:\"lazygit\" "
                    + "key:\(chord) git:true persist:dir icon:git title:\"Open Lazygit\" "
                    + "height:0.78 — ignored",
                category: .config)
        case .diffViewer:
            Log.warning(
                "GeneralConfig: `diff_viewer` was removed — reviewing is a tool float now; "
                    + "replace this keybind with: float = title:Review command:\"zen-review\" "
                    + "key:\(chord) git:true persist:dir icon:checklist — ignored",
                category: .config)
        }
    }
}
