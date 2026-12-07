import TerminalKit
import Testing

@testable import ZenTerm

struct GeneralConfigFieldCoverageTests {
    private enum Disposition {
        case liveApplied
        case liveViaTheme
        case readAtUse
        case relaunchOnly
    }

    private typealias Entry = (Disposition, (inout GeneralConfig) -> Void)

    private static let fields: [String: Entry] = [
        "cursorStyle": (.liveApplied, { $0.cursorStyle = $0.cursorStyle == .block ? .bar : .block }),
        "cursorBlink": (.liveApplied, { $0.cursorBlink.toggle() }),
        "cursorThickness": (.liveApplied, { $0.cursorThickness += 1 }),
        "optionAsAlt": (.liveApplied, { $0.optionAsAlt.toggle() }),
        "fontThicken": (.liveApplied, { $0.fontThicken.toggle() }),
        "scrollMultiplier": (.liveApplied, { $0.scrollMultiplier += 1 }),
        "cursorShader": (.liveApplied, { $0.cursorShader = "shader" }),
        "backgroundAlpha": (.liveApplied, { $0.backgroundAlpha -= 0.1 }),
        "windowChrome": (.liveApplied, { $0.windowChrome.toggle() }),
        "backdropAlpha": (.liveApplied, { $0.backdropAlpha -= 0.1 }),
        "windowGutter": (.liveApplied, { $0.windowGutter += 1 }),
        "panelGap": (.liveApplied, { $0.panelGap += 1 }),
        "hiddenToolbarButtons": (.liveApplied, { $0.hiddenToolbarButtons = [ToolbarButton.allCases[0]] }),
        "paneHeaders": (.liveApplied, { $0.paneHeaders.toggle() }),
        "reduceMotion": (.liveApplied, { $0.reduceMotion = .on }),
        "toastDuration": (.liveApplied, { $0.toastDuration += 1 }),
        "automaticUpdateChecks": (.liveApplied, { $0.automaticUpdateChecks.toggle() }),
        "keepAwakeDisplay": (.liveApplied, { $0.keepAwakeDisplay.toggle() }),
        "keepAwakeBatteryStop": (.liveApplied, { $0.keepAwakeBatteryStop = 20 }),
        "keepAwakeGrace": (.liveApplied, { $0.keepAwakeGrace += 1 }),
        "sshHosts": (.liveApplied, { $0.sshHosts = [SSHHostEntry(alias: "host")] }),
        "floats": (.liveApplied, { $0.floats = [.scratch] }),
        "keymap": (.liveApplied, { $0.keymap = [:] }),
        "unboundActions": (.liveApplied, { $0.unboundActions = [.splitHorizontal] }),
        "configDiagnostics": (
            .liveApplied,
            { $0.configDiagnostics = [ConfigDiagnostic(scope: .keybindLine, problem: .unparseableLine("x"))] }
        ),
        "themeName": (.liveViaTheme, { $0.themeName = "other" }),
        "accentColor": (.liveViaTheme, { $0.accentColor = AccentSlot.allCases[0] }),
        "fontName": (.liveViaTheme, { $0.fontName += "x" }),
        "fontSize": (.liveViaTheme, { $0.fontSize += 1 }),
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
        "ai": (.readAtUse, { $0.ai = "claude" }),
        "agents": (.readAtUse, { $0.agents = ["codex"] }),
        "debug": (.relaunchOnly, { $0.debug.toggle() }),
        "sessionPersistence": (.relaunchOnly, { $0.sessionPersistence.toggle() }),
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
            case .liveApplied: #expect(change != [], "\(name) is not compared in ConfigChange")
            case .liveViaTheme: break
            case .readAtUse, .relaunchOnly: #expect(change == [], "\(name) is compared in ConfigChange")
            }
        }
    }
}
