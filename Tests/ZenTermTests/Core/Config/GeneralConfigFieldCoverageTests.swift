import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct GeneralConfigFieldCoverageTests {
    private enum Disposition {
        case live(ConfigChange)
        case themeInput
        case readAtUse
        case relaunchOnly
    }

    private typealias Entry = (Disposition, (inout GeneralConfig) -> Void)

    private static let fields: [String: Entry] = [
        "cursorStyle": (.live(.terminalBehavior), { $0.cursorStyle = $0.cursorStyle == .block ? .bar : .block }),
        "cursorBlink": (.live(.terminalBehavior), { $0.cursorBlink.toggle() }),
        "cursorThickness": (.live(.terminalBehavior), { $0.cursorThickness += 1 }),
        "optionAsAlt": (.live(.terminalBehavior), { $0.optionAsAlt.toggle() }),
        "fontThicken": (.live(.terminalBehavior), { $0.fontThicken.toggle() }),
        "scrollMultiplier": (.live(.terminalBehavior), { $0.scrollMultiplier += 1 }),
        "cursorShader": (.live(.terminalBehavior), { $0.cursorShader = "shader" }),
        "backgroundAlpha": (.live(.terminalBehavior), { $0.backgroundAlpha -= 0.1 }),
        "windowChrome": (.live(.chromeLayout), { $0.windowChrome.toggle() }),
        "backdropAlpha": (.live(.chromeLayout), { $0.backdropAlpha -= 0.1 }),
        "panelGap": (.live(.chromeLayout), { $0.panelGap += 1 }),
        "hiddenToolbarButtons": (.live(.toolbarButtons), { $0.hiddenToolbarButtons = [ToolbarButton.allCases[0]] }),
        "favoriteCommands": (.live(.favorites), { $0.favoriteCommands = [.command(.newTab)] }),
        "machineTiles": (.live(.chromeLayout), { $0.machineTiles.toggle() }),
        "machineTileTitles": (.live(.chromeLayout), { $0.machineTileTitles.toggle() }),
        "paneHeaders": (.live(.chromeLayout), { $0.paneHeaders.toggle() }),
        "tabBarPosition": (.live(.chromeLayout), { $0.tabBarPosition = .top }),
        "agentProcesses": (.live(.chromeLayout), { $0.agentProcesses.toggle() }),
        "reduceMotion": (.live(.motion), { $0.reduceMotion = .on }),
        "iconStyle": (.live(.iconStyle), { $0.iconStyle = .neutral }),
        "toastDuration": (.live(.toasts), { $0.toastDuration += 1 }),
        "automaticUpdateChecks": (.live(.updates), { $0.automaticUpdateChecks.toggle() }),
        "keepAwakeDisplay": (.live(.keepAwake), { $0.keepAwakeDisplay.toggle() }),
        "keepAwakeBatteryStop": (.live(.keepAwake), { $0.keepAwakeBatteryStop = 20 }),
        "keepAwakeGrace": (.live(.keepAwake), { $0.keepAwakeGrace += 1 }),
        "menuBarWithWindows": (.live(.menuBar), { $0.menuBarWithWindows.toggle() }),
        "floats": (.live(.floats), { $0.floats = [.scratch] }),
        "keymap": (.live(.keymap), { $0.keymap = [:] }),
        "unboundActions": (.live(.keymap), { $0.unboundActions = [.command(.splitHorizontal)] }),
        "configDiagnostics": (
            .live(.diagnostics),
            { $0.configDiagnostics = [ConfigDiagnostic(scope: .keybindLine, problem: .unparseableLine("x"))] }
        ),
        "themeName": (.themeInput, { $0.themeName = "other" }),
        "accentColor": (.themeInput, { $0.accentColor = AccentSlot.allCases[0] }),
        "fontName": (.live(.theme), { $0.fontName += "x" }),
        "fontSize": (.live(.theme), { $0.fontSize += 1 }),
        "bottomDrawerFraction": (.readAtUse, { $0.bottomDrawerFraction += 0.1 }),
        "rightDrawerFraction": (.readAtUse, { $0.rightDrawerFraction += 0.1 }),
        "drawerResizeStep": (.readAtUse, { $0.drawerResizeStep += 1 }),
        "maxDrawerFraction": (.readAtUse, { $0.maxDrawerFraction -= 0.1 }),
        "agentNotifications": (.readAtUse, { $0.agentNotifications.toggle() }),
        "attentionToast": (.readAtUse, { $0.attentionToast = .sticky }),
        "completionToast": (.readAtUse, { $0.completionToast = .sticky }),
        "shell": (.readAtUse, { $0.shell = "/bin/sh" }),
        "shellArgs": (.readAtUse, { $0.shellArgs = ["-x"] }),
        "tabInheritCWD": (.readAtUse, { $0.tabInheritCWD.toggle() }),
        "tabStartsInWorkspace": (.readAtUse, { $0.tabStartsInWorkspace.toggle() }),
        "ai": (.readAtUse, { $0.ai = "claude" }),
        "agents": (.readAtUse, { $0.agents = ["codex"] }),
        "debug": (.relaunchOnly, { $0.debug.toggle() }),
    ]

    private static let color = TerminalColor(red: 20, green: 30, blue: 40)

    private static func theme(_ config: GeneralConfig) -> AppTheme {
        let terminal = TerminalTheme(
            fontName: config.fontName, fontSize: config.fontSize, background: color, foreground: color,
            cursor: color, selectionBackground: color, ansi: Array(repeating: color, count: 16))
        return AppTheme(terminal: terminal, chrome: ChromeThemeDeriver.derive(from: terminal))
    }

    @Test func everyFieldHasADisposition() {
        let names = Set(Mirror(reflecting: GeneralConfig.builtIn).children.compactMap(\.label))
        #expect(names.subtracting(Self.fields.keys).sorted() == [])
        #expect(Set(Self.fields.keys).subtracting(names).sorted() == [])
    }

    @Test func dispositionMatchesConfigChange() {
        for (name, (disposition, mutate)) in Self.fields {
            let old = GeneralConfig.builtIn
            var new = old
            mutate(&new)
            #expect(new != old, "\(name) mutator changes nothing")
            let change = ConfigChange.between(
                old: old, new: new, oldTheme: Self.theme(old), newTheme: Self.theme(new))
            switch disposition {
            case .live(let expected): #expect(change == expected, "\(name) does not yield \(expected)")
            case .themeInput, .readAtUse, .relaunchOnly: #expect(change == [], "\(name) is compared in ConfigChange")
            }
        }
    }
}
