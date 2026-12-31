import TerminalKit
import XCTest
import ZenTermCore

@testable import ZenTerm

final class AccentColorConfigTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-accent-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        ConfigLoader.defaultRootOverrideForTesting = tempRoot
    }

    override func tearDownWithError() throws {
        ConfigReset.toBuiltIn()
        try? FileManager.default.removeItem(at: tempRoot)
        try super.tearDownWithError()
    }

    private func writeConfig(_ text: String) throws {
        try text.write(
            to: tempRoot.appendingPathComponent("config"), atomically: true, encoding: .utf8)
    }

    func test_hueName_parsesToItsSlot() throws {
        try writeConfig("accent-color = bright-cyan\n")
        let config = ConfigLoader.loadConfig()
        XCTAssertEqual(config.general.accentColor, .brightCyan)
        XCTAssertTrue(config.diagnostics.isEmpty)
    }

    func test_tokenIsCaseInsensitive() throws {
        try writeConfig("accent-color = Magenta\n")
        XCTAssertEqual(ConfigLoader.loadConfig().general.accentColor, .magenta)
    }

    func test_absentKey_leavesTheSlotUnset() throws {
        try writeConfig("font-size = 13\n")
        XCTAssertNil(ConfigLoader.loadConfig().general.accentColor)
    }

    func test_unknownToken_fallsBackAndReportsOnTheRow() throws {
        try writeConfig("accent-color = chartreuse\n")
        let config = ConfigLoader.loadConfig()

        XCTAssertNil(config.general.accentColor)
        XCTAssertTrue(
            config.diagnostics.contains { $0.scope == .setting(key: "accent-color") },
            "expected a diagnostic scoped to the accent-color row, got: \(config.diagnostics)")
    }

    func test_theKeyReachesTheResolvedChromeAccent() throws {
        try writeConfig("accent-color = magenta\n")
        AppConfig.reload()

        XCTAssertEqual(Theme.current.chrome.accent, Theme.current.terminal.ansi[5])
        XCTAssertEqual(Theme.current.terminal.cursor, Theme.current.terminal.ansi[5], "the cursor follows the accent")
        XCTAssertNotEqual(
            Theme.current.chrome.accent,
            Theme.current.terminal.ansi[AccentSlot.themeDefault.ansiIndex],
            "the key has not moved the accent off its default slot")
        XCTAssertEqual(Theme.current.chrome.info, Theme.current.terminal.ansi[4])
        XCTAssertEqual(Theme.current.chrome.destructive, Theme.current.terminal.ansi[1])
    }

    private func writeTheme(_ name: String, _ text: String) throws {
        let themes = tempRoot.appendingPathComponent("themes", isDirectory: true)
        try FileManager.default.createDirectory(at: themes, withIntermediateDirectories: true)
        try text.write(to: themes.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    func test_withNoTheme_theAccentIsZenInks() throws {
        try writeConfig("font-size = 13\n")
        AppConfig.reload()

        XCTAssertEqual(Theme.current.themeAccent, .green)
        XCTAssertEqual(Theme.current.chrome.accent, Theme.zenInk.ansi[AccentSlot.green.ansiIndex])
        XCTAssertEqual(Theme.current.terminal.cursor, Theme.current.chrome.accent)
    }

    func test_aThemesOwnKey_picksItsAccent() throws {
        try writeTheme("own", "palette = 6=#00ffff\naccent-color = Cyan\n")
        try writeConfig("theme = own\n")
        AppConfig.reload()

        XCTAssertEqual(Theme.current.themeAccent, .cyan)
        XCTAssertEqual(Theme.current.chrome.accent, TerminalColor(hex: "#00ffff"))
    }

    func test_aThemeWithoutTheKey_takesBlue() throws {
        try writeTheme("plain", "palette = 4=#0000ff\n")
        try writeConfig("theme = plain\n")
        AppConfig.reload()

        XCTAssertEqual(Theme.current.themeAccent, .blue)
        XCTAssertEqual(Theme.current.chrome.accent, TerminalColor(hex: "#0000ff"))
    }

    func test_anUnknownThemeToken_takesBlue() throws {
        try writeTheme("typo", "palette = 4=#0000ff\naccent-color = chartreuse\n")
        try writeConfig("theme = typo\n")
        AppConfig.reload()

        XCTAssertEqual(Theme.current.chrome.accent, TerminalColor(hex: "#0000ff"))
    }

    func test_configKey_overridesTheThemesOwn() throws {
        try writeTheme("own", "palette = 5=#ff00ff\npalette = 6=#00ffff\naccent-color = cyan\n")
        try writeConfig("theme = own\naccent-color = magenta\n")
        AppConfig.reload()

        XCTAssertEqual(Theme.current.chrome.accent, TerminalColor(hex: "#ff00ff"))
        XCTAssertEqual(Theme.current.themeAccent, .cyan, "the theme's own pick stays known for Settings")
    }

    func test_theSlotReResolvesAgainstANewTheme() throws {
        let themes = tempRoot.appendingPathComponent("themes", isDirectory: true)
        try FileManager.default.createDirectory(at: themes, withIntermediateDirectories: true)
        try "palette = 2=#00ff00\n".write(
            to: themes.appendingPathComponent("greenish"), atomically: true, encoding: .utf8)

        try writeConfig("accent-color = green\ntheme = greenish\n")
        AppConfig.reload()

        XCTAssertEqual(Theme.current.chrome.accent, TerminalColor(hex: "#00ff00"))
    }
}
