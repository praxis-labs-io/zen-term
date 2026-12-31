import TerminalKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct GeneralConfigFieldCoverageTests {
    private enum Disposition {
        case live(ConfigChange)
        case themeInput
        case readAtUse
        case relaunchOnly
        case readThroughLoadedConfig
    }

    private typealias Entry = (Disposition, (inout LoadedConfig) -> Void)

    private static let oneFloat = LoadedConfig(reading: "float = title:x command:c key:cmd+y").general.floats

    private static let fields: [String: Entry] = [
        "cursorStyle": (.live(.terminalBehavior), { $0.general.cursorStyle = .bar }),
        "cursorBlink": (.live(.terminalBehavior), { $0.general.cursorBlink.toggle() }),
        "cursorThickness": (.live(.terminalBehavior), { $0.general.cursorThickness += 1 }),
        "optionAsAlt": (.live(.terminalBehavior), { $0.general.optionAsAlt.toggle() }),
        "fontThicken": (.live(.terminalBehavior), { $0.general.fontThicken.toggle() }),
        "scrollMultiplier": (.live(.terminalBehavior), { $0.general.scrollMultiplier += 1 }),
        "cursorShader": (.live(.terminalBehavior), { $0.general.cursorShader = "shader" }),
        "backgroundAlpha": (.live(.terminalBehavior), { $0.general.backgroundAlpha -= 0.1 }),
        "windowChrome": (.live(.chromeLayout), { $0.general.windowChrome.toggle() }),
        "backdropAlpha": (.live(.chromeLayout), { $0.general.backdropAlpha -= 0.1 }),
        "paneGap": (.live(.chromeLayout), { $0.general.paneGap += 1 }),
        "hiddenToolbarButtons": (.live(.toolbarButtons), { $0.general.hiddenToolbarButtons = [.scratch] }),
        "favoriteCommands": (.live(.favorites), { $0.general.favoriteCommands = [.command(.newTab)] }),
        "machineTiles": (.live(.chromeLayout), { $0.general.machineTiles.toggle() }),
        "machineTileTitles": (.live(.chromeLayout), { $0.general.machineTileTitles.toggle() }),
        "paneHeaders": (.live(.chromeLayout), { $0.general.paneHeaders.toggle() }),
        "tabBarPosition": (.live(.chromeLayout), { $0.general.tabBarPosition = .top }),
        "agentProcesses": (.live(.chromeLayout), { $0.general.agentProcesses.toggle() }),
        "reduceMotion": (.live(.motion), { $0.general.reduceMotion = .on }),
        "iconStyle": (.live(.iconStyle), { $0.general.iconStyle = .neutral }),
        "toastDuration": (.live(.toasts), { $0.general.toastDuration += 1 }),
        "automaticUpdateChecks": (.live(.updates), { $0.general.automaticUpdateChecks.toggle() }),
        "keepAwakeDisplay": (.live(.keepAwake), { $0.general.keepAwakeDisplay.toggle() }),
        "keepAwakeBatteryStop": (.live(.keepAwake), { $0.general.keepAwakeBatteryStop = 20 }),
        "keepAwakeGrace": (.live(.keepAwake), { $0.general.keepAwakeGrace += 1 }),
        "menuBarWithWindows": (.live(.menuBar), { $0.general.menuBarWithWindows.toggle() }),
        "themeName": (.themeInput, { $0.general.themeName = "other" }),
        "accentColor": (.themeInput, { $0.general.accentColor = AccentSlot.allCases[0] }),
        "fontName": (.live(.theme), { $0.general.fontName += "x" }),
        "fontSize": (.live(.theme), { $0.general.fontSize += 1 }),
        "bottomDrawerFraction": (.readAtUse, { $0.general.bottomDrawerFraction += 0.1 }),
        "rightDrawerFraction": (.readAtUse, { $0.general.rightDrawerFraction += 0.1 }),
        "drawerResizeStep": (.readAtUse, { $0.general.drawerResizeStep += 1 }),
        "maxDrawerFraction": (.readAtUse, { $0.general.maxDrawerFraction -= 0.1 }),
        "agentNotifications": (.readAtUse, { $0.general.agentNotifications.toggle() }),
        "attentionToast": (.readAtUse, { $0.general.attentionToast = .sticky }),
        "completionToast": (.readAtUse, { $0.general.completionToast = .sticky }),
        "shell": (.readAtUse, { $0.general.shell = "/bin/sh" }),
        "shellArgs": (.readAtUse, { $0.general.shellArgs = ["-x"] }),
        "tabInheritCwd": (.readAtUse, { $0.general.tabInheritCwd.toggle() }),
        "tabStartsInWorkspace": (.readAtUse, { $0.general.tabStartsInWorkspace.toggle() }),
        "agents": (.readAtUse, { $0.general.agents = ["codex"] }),
        "debug": (.relaunchOnly, { $0.general.debug.toggle() }),
        "keybinds": (.readThroughLoadedConfig, { $0.general.keybinds = [.unbind(.command(.newTab))] }),
        "floats": (.readThroughLoadedConfig, { $0.general.floats = oneFloat }),
    ]

    private static let loadedFields: [String: Entry] = [
        "floats": (.live(.floats), { $0.floats = [.scratch] }),
        "keymap": (.live(.keymap), { $0.keymap = [:] }),
        "unboundActions": (.live(.keymap), { $0.unboundActions = [.command(.splitHorizontal)] }),
        "diagnostics": (
            .live(.diagnostics),
            { $0.diagnostics = [ConfigWarning(scope: .keybindLine, problem: .unusableBind(KeyChord(key: "x")))] }
        ),
    ]

    private static let color = TerminalColor(red: 20, green: 30, blue: 40)

    private static func theme(_ config: GeneralConfig) -> AppTheme {
        let terminal = TerminalTheme(
            fontName: config.fontName, fontSize: config.fontSize, background: color, foreground: color,
            cursor: color, selectionBackground: color, ansi: Array(repeating: color, count: 16))
        return AppTheme(terminal: terminal, chrome: ChromeThemeDeriver.derive(from: terminal))
    }

    @Test func everyFieldHasADisposition() {
        #expect(Self.names(in: GeneralConfig.builtIn) == Self.fields.keys.sorted())
        #expect(Self.names(in: LoadedConfig.builtIn) == (Self.loadedFields.keys + ["general"]).sorted())
    }

    private static func names(in config: Any) -> [String] {
        Mirror(reflecting: config).children.compactMap(\.label).sorted()
    }

    @Test func dispositionMatchesConfigChange() {
        for (name, (disposition, mutate)) in Array(Self.fields) + Array(Self.loadedFields) {
            let old = LoadedConfig.builtIn
            var new = old
            mutate(&new)
            #expect(new != old, "\(name) mutator changes nothing")
            let change = ConfigChange.between(
                old: old, new: new, oldTheme: Self.theme(old.general), newTheme: Self.theme(new.general))
            switch disposition {
            case .live(let expected): #expect(change == expected, "\(name) does not yield \(expected)")
            case .themeInput, .readAtUse, .relaunchOnly, .readThroughLoadedConfig:
                #expect(change == [], "\(name) is compared in ConfigChange")
            }
        }
    }
}
