import TerminalKit
import XCTest
import ZenTermCore

@testable import ZenTerm

final class ConfigChangeTests: XCTestCase {
    private static func terminalTheme(fontName: String = "Menlo", fontSize: CGFloat = 14)
        -> TerminalTheme
    {
        let color = TerminalColor(red: 20, green: 30, blue: 40)
        return TerminalTheme(
            fontName: fontName, fontSize: fontSize, background: color, foreground: color,
            cursor: color, selectionBackground: color, ansi: Array(repeating: color, count: 16))
    }

    private func theme(_ config: GeneralConfig) -> AppTheme {
        let terminal = Self.terminalTheme(fontName: config.fontName, fontSize: config.fontSize)
        return AppTheme(terminal: terminal, chrome: ChromeThemeDeriver.derive(from: terminal))
    }

    private func change(
        from mutate: (inout LoadedConfig) -> Void, oldTheme: AppTheme? = nil, newTheme: AppTheme? = nil
    ) -> ConfigChange {
        let old = LoadedConfig.builtIn
        var new = old
        mutate(&new)
        let base = theme(old.general)
        return ConfigChange.between(
            old: old, new: new, oldTheme: oldTheme ?? base, newTheme: newTheme ?? base)
    }

    func test_identicalConfigAndTheme_yieldsNoChange() {
        XCTAssertEqual(change(from: { _ in }), [])
    }

    func test_keybindRebind_yieldsKeymapOnly() {
        let result = change(from: {
            $0.keymap[KeyChord(command: true, shift: true, option: true, control: true, key: "q")] =
                .command(.splitHorizontal)
        })
        XCTAssertEqual(result, .keymap)
    }

    func test_unboundActionAlone_yieldsKeymap() {
        let result = change(from: { $0.unboundActions = [.command(.checkForUpdates)] })
        XCTAssertEqual(result, .keymap)
    }

    func test_keybindRebind_doesNotYieldChromeLayout() {
        let result = change(from: {
            $0.keymap[KeyChord(command: true, shift: true, option: true, control: true, key: "q")] =
                .command(.splitHorizontal)
        })
        XCTAssertFalse(result.contains(.chromeLayout))
        XCTAssertFalse(result.contains(.theme))
        XCTAssertFalse(result.contains(.terminalBehavior))
        XCTAssertFalse(result.contains(.floats))
    }

    func test_eachChromeLayoutField_yieldsChromeLayout() {
        XCTAssertEqual(change(from: { $0.general.windowChrome.toggle() }), .chromeLayout)
        XCTAssertEqual(change(from: { $0.general.paneHeaders.toggle() }), .chromeLayout)
        XCTAssertEqual(change(from: { $0.general.agentProcesses.toggle() }), .chromeLayout)
        XCTAssertEqual(change(from: { $0.general.backdropAlpha += 0.1 }), .chromeLayout)
        XCTAssertEqual(change(from: { $0.general.paneGap += 4 }), .chromeLayout)
    }

    func test_eachTerminalBehaviorField_yieldsTerminalBehavior() {
        XCTAssertEqual(change(from: { $0.general.cursorStyle = .bar }), .terminalBehavior)
        XCTAssertEqual(change(from: { $0.general.cursorBlink.toggle() }), .terminalBehavior)
        XCTAssertEqual(change(from: { $0.general.cursorThickness += 1 }), .terminalBehavior)
        XCTAssertEqual(change(from: { $0.general.optionAsAlt.toggle() }), .terminalBehavior)
        XCTAssertEqual(change(from: { $0.general.scrollMultiplier += 0.5 }), .terminalBehavior)
        XCTAssertEqual(change(from: { $0.general.cursorShader = "cursor_blaze" }), .terminalBehavior)
        XCTAssertEqual(change(from: { $0.general.backgroundAlpha = 0.6 }), .terminalBehavior)
    }

    func test_remainingKinds_eachYieldTheirOwn() {
        let float = ToolFloat(
            id: "notes", order: 0, title: "Notes", icon: ToolFloatConfig.defaultIcon, command: "ls",
            dir: nil, widthFraction: 0.85, heightFraction: 0.85, requiresGitRepo: false,
            persist: .ephemeral, toggle: KeyChord(command: true, shift: true, key: "n"))
        XCTAssertEqual(change(from: { $0.floats = [float] }), .floats)
        XCTAssertEqual(change(from: { $0.general.reduceMotion = .on }), .motion)
        XCTAssertEqual(change(from: { $0.general.automaticUpdateChecks.toggle() }), .updates)
        XCTAssertEqual(change(from: { $0.general.hiddenToolbarButtons = [.scratch] }), .toolbarButtons)
        XCTAssertEqual(change(from: { $0.general.toastDuration = 9 }), .toasts)
        XCTAssertEqual(
            change(from: {
                $0.diagnostics = [ConfigWarning(scope: .keybindLine, problem: .unusableBind(KeyChord(key: "x")))]
            }), .diagnostics)
    }

    func test_themeMove_yieldsTheme() {
        let terminal = Self.terminalTheme(fontSize: 22)
        let other = AppTheme(terminal: terminal, chrome: ChromeThemeDeriver.derive(from: terminal))
        XCTAssertEqual(change(from: { _ in }, newTheme: other), .theme)
    }

    func test_fontChange_reachesObserversAsTheme() {
        let old = LoadedConfig.builtIn
        var new = old
        new.general.fontSize = 20
        let result = ConfigChange.between(
            old: old, new: new, oldTheme: theme(old.general), newTheme: theme(new.general))
        XCTAssertTrue(result.contains(.theme))
    }

    func test_severalFieldsAtOnce_yieldTheUnion() {
        let result = change(from: {
            $0.general.paneGap += 4
            $0.general.reduceMotion = .off
            $0.general.cursorBlink.toggle()
        })
        XCTAssertEqual(result, [.chromeLayout, .motion, .terminalBehavior])
    }

    func test_notificationWithoutUserInfo_readsAsAll() {
        let note = Notification(name: .configDidChange)
        XCTAssertEqual(ConfigChange.from(note), .all)
    }

    func test_notificationWithWrongTypeUnderTheKey_readsAsAll() {
        let note = Notification(
            name: .configDidChange, object: nil, userInfo: [ConfigChange.userInfoKey: "nonsense"])
        XCTAssertEqual(ConfigChange.from(note), .all)
    }

    func test_notificationWithAChangeSet_readsItBack() {
        let note = Notification(
            name: .configDidChange, object: nil,
            userInfo: [ConfigChange.userInfoKey: ConfigChange.keymap])
        XCTAssertEqual(ConfigChange.from(note), .keymap)
    }

    func test_toastDismissalModes_yieldNoChange() {
        XCTAssertEqual(change(from: { $0.general.attentionToast = .auto }), [])
        XCTAssertEqual(change(from: { $0.general.completionToast = .auto }), [])
    }

    func test_allContainsEveryKind() {
        for kind: ConfigChange in [
            .theme, .chromeLayout, .terminalBehavior, .floats, .keymap, .motion, .diagnostics, .updates,
            .toolbarButtons, .toasts, .iconStyle,
        ] {
            XCTAssertTrue(ConfigChange.all.contains(kind), "\(kind.rawValue) missing from .all")
        }
    }

    func test_eachKeepAwakeKey_yieldsKeepAwakeOnly() {
        XCTAssertEqual(change(from: { $0.general.keepAwakeDisplay = true }), .keepAwake)
        XCTAssertEqual(change(from: { $0.general.keepAwakeBatteryStop = nil }), .keepAwake)
        XCTAssertEqual(change(from: { $0.general.keepAwakeGrace = 5 }), .keepAwake)
    }

    func test_iconStyle_yieldsIconStyleOnly() {
        XCTAssertEqual(change(from: { $0.general.iconStyle = .neutral }), .iconStyle)
    }
}
