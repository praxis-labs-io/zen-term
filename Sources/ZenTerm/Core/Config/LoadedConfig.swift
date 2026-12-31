import Foundation
import ZenTermCore

// The settings the core reads, with what only this Mac can judge: its keyboard, its menu and its folders.
struct LoadedConfig: Equatable {
    var general: GeneralConfig
    var floats: [ToolFloat]
    var keymap: Keymap
    // Carried beside `keymap`: an action missing from it is either unbound or a collision.
    var unboundActions: Set<KeyAction>
    var diagnostics: [ConfigWarning]

    static let builtIn = LoadedConfig(
        general: .builtIn, floats: [], keymap: DefaultShortcuts.map, unboundActions: [], diagnostics: [])

    static var current: LoadedConfig { AppConfig.state.config }

    static func reloadCurrent() { AppConfig.state.config = ConfigLoader.loadConfig() }
}

extension LoadedConfig {
    init(reading text: String) {
        let parsed = parseConfig(
            text: text, composed: text.precomposedStringWithCanonicalMapping, platform: .mac, home: NSHomeDirectory())
        ConfigLog.write(parsed)
        let floats = parsed.config.floats.map { ToolFloat($0) }
        let assembled = ConfiguredKeymap(floats: floats, keybinds: parsed.config.keybinds)
        self.init(
            general: parsed.config, floats: floats, keymap: assembled.map, unboundActions: assembled.unbound,
            diagnostics: parsed.diagnostics.map { ConfigWarning($0) } + assembled.diagnostics)
    }
}
