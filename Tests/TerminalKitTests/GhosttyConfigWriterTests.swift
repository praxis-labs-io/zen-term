import XCTest
import ZenTermCore

@testable import TerminalKit

final class GhosttyConfigWriterTests: XCTestCase {
    private let theme = TerminalTheme(
        fontName: "JetBrainsMono Nerd Font Mono",
        fontSize: 14,
        colors: TerminalColors(
            background: Rgb(r: 0x19, g: 0x17, b: 0x24), foreground: Rgb(r: 0xE0, g: 0xDE, b: 0xF4),
            cursor: Rgb(r: 0xEA, g: 0x9A, b: 0x97), selectionBackground: Rgb(r: 0x39, g: 0x35, b: 0x52),
            selectionForeground: Rgb(r: 0xE1, g: 0xDF, b: 0xF5), searchForeground: Rgb(r: 0xE2, g: 0xE0, b: 0xF6),
            searchBackground: Rgb(r: 0x55, g: 0x49, b: 0x68), searchSelectedForeground: Rgb(r: 0x1A, g: 0x18, b: 0x25),
            searchSelectedBackground: Rgb(r: 0xC4, g: 0xA7, b: 0xE7),
            palette: (0..<16).map { Rgb(r: UInt8($0), g: UInt8($0), b: UInt8($0)) })
    )

    func test_themeColorsAndFontEmitted() {
        let text = GhosttyConfigWriter.configText(for: theme)
        XCTAssertTrue(text.contains("font-family = JetBrainsMono Nerd Font Mono\n"))
        XCTAssertTrue(text.contains("font-size = 14.0\n"))
        XCTAssertTrue(text.contains("background = #191724\n"))
        XCTAssertTrue(text.contains("foreground = #e0def4\n"))
        XCTAssertTrue(text.contains("cursor-color = #ea9a97\n"))
        XCTAssertTrue(text.contains("selection-background = #393552\n"))
        XCTAssertTrue(text.contains("selection-foreground = #e1dff5\n"))
        XCTAssertTrue(text.contains("search-foreground = #e2e0f6\n"))
        XCTAssertTrue(text.contains("search-background = #554968\n"))
        XCTAssertTrue(text.contains("search-selected-foreground = #1a1825\n"))
        XCTAssertTrue(text.contains("search-selected-background = #c4a7e7\n"))
    }

    func test_all16PaletteEntriesEmitted() {
        let text = GhosttyConfigWriter.configText(for: theme)
        for index in 0..<16 {
            let hex = String(format: "#%02x%02x%02x", index, index, index)
            XCTAssertTrue(text.contains("palette = \(index)=\(hex)\n"), "missing palette \(index)")
        }
    }

    func test_nilThemeStillEmitsBehaviorBaseline() {
        let text = GhosttyConfigWriter.configText(for: nil)
        XCTAssertTrue(text.contains("cursor-style = block\n"))
        XCTAssertTrue(text.contains("shell-integration-features = no-cursor\n"))
        XCTAssertTrue(text.contains("term = xterm-256color\n"))
        XCTAssertTrue(text.contains("mouse-hide-while-typing = true\n"))
        XCTAssertFalse(text.contains("font-family"))
        XCTAssertFalse(text.contains("palette"))
    }

    // Ghostty's ssh features wrap `ssh` in `$GHOSTTY_BIN_DIR/ghostty +ssh`, a binary zen-term does not ship.
    func test_generatedConfigEnablesNoSshFeature() {
        let text = GhosttyConfigWriter.configText(for: theme)
        let features = text.split(separator: "\n")
            .filter { $0.hasPrefix("shell-integration-features") }
            .flatMap { $0.split(separator: "=", maxSplits: 1).last?.split(separator: ",") ?? [] }
            .map { $0.trimmingCharacters(in: .whitespaces) }
        XCTAssertFalse(features.isEmpty)
        XCTAssertFalse(features.contains { $0.hasPrefix("ssh-") }, "enabled: \(features)")
    }

    // `deny` drops an OSC 52 read unanswered, and `allow` hands it the clipboard; `ask` reaches the denying callback.
    func test_generatedConfigRoutesClipboardReadsToTheConfirmCallback() {
        XCTAssertTrue(GhosttyConfigWriter.configText(for: theme).contains("clipboard-read = ask\n"))
    }

    func test_writeConfigProducesLoadableFile() throws {
        let path = try XCTUnwrap(GhosttyConfigWriter.writeConfig(for: theme))
        let written = try String(contentsOfFile: path, encoding: .utf8)
        XCTAssertEqual(written, GhosttyConfigWriter.configText(for: theme))
    }

    func test_nilBehaviorEmitsHistoricalBaseline() {
        let text = GhosttyConfigWriter.configText(for: theme, behavior: nil)
        XCTAssertTrue(text.contains("cursor-style = block\n"))
        XCTAssertTrue(text.contains("cursor-style-blink = true\n"))
        XCTAssertTrue(text.contains("macos-option-as-alt = true\n"))
    }

    func test_customBehaviorEmitted() {
        let behavior = TerminalBehavior(
            cursorStyle: .bar, cursorBlink: false, cursorThickness: 4, optionAsAlt: false)
        let text = GhosttyConfigWriter.configText(for: theme, behavior: behavior)
        XCTAssertTrue(text.contains("cursor-style = bar\n"))
        XCTAssertTrue(text.contains("cursor-style-blink = false\n"))
        XCTAssertTrue(text.contains("macos-option-as-alt = false\n"))
        XCTAssertTrue(text.contains("adjust-cursor-thickness = 3\n"))
    }

    func test_cursorThickness_ofOne_emitsNoAdjustment() {
        let text = GhosttyConfigWriter.configText(for: theme, behavior: TerminalBehavior(cursorThickness: 1))
        XCTAssertFalse(text.contains("adjust-cursor-thickness"))
    }

    func test_fontThicken_emitsGhosttyKeyWhenOn() {
        let text = GhosttyConfigWriter.configText(for: theme, behavior: TerminalBehavior(fontThicken: true))
        XCTAssertTrue(text.contains("font-thicken = true\n"))
    }

    func test_fontThicken_defaultsOff_emittingNoKey() {
        XCTAssertFalse(TerminalBehavior().fontThicken)
        XCTAssertFalse(
            GhosttyConfigWriter.configText(for: theme, behavior: TerminalBehavior())
                .contains("font-thicken"))
    }

    func test_variantConfig_writesItsOwnFile_leavingTheAppGlobalOneIntact() throws {
        let shared = try XCTUnwrap(GhosttyConfigWriter.writeConfig(for: theme, fontSize: 13))
        let perSurface = try XCTUnwrap(
            GhosttyConfigWriter.writeConfig(for: theme, variant: "surface", fontSize: 21))
        XCTAssertNotEqual(shared, perSurface)
        let sharedText = try String(contentsOfFile: shared, encoding: .utf8)
        XCTAssertTrue(sharedText.contains("font-size = 13.0\n"))
    }

    func test_backgroundAlphaEmitsGhosttyOpacityKey() {
        let behavior = TerminalBehavior(backgroundAlpha: 0.7)
        let text = GhosttyConfigWriter.configText(for: theme, behavior: behavior)
        XCTAssertTrue(text.contains("background-opacity = 0.7\n"))
    }

    func test_solidBackground_emitsNoOpacityKey() {
        let text = GhosttyConfigWriter.configText(for: theme, behavior: TerminalBehavior())
        XCTAssertFalse(text.contains("background-opacity"))
    }

    func test_configTextEmitsAnUnbindLineForEveryTakenBackChord() {
        let text = GhosttyConfigWriter.configText(for: nil)

        for trigger in GhosttyUnboundChords.triggers {
            XCTAssertTrue(
                text.contains("keybind = \(trigger)=unbind\n"), "no unbind line for \(trigger)")
        }
        for trigger in GhosttyUnboundChords.kept {
            XCTAssertFalse(
                text.contains("keybind = \(trigger)=unbind"), "\(trigger) is kept, not unbound")
        }
    }

    func test_defaultBehavior() {
        let behavior = TerminalBehavior()
        XCTAssertEqual(behavior.cursorStyle, .block)
        XCTAssertTrue(behavior.cursorBlink)
        XCTAssertEqual(behavior.cursorThickness, 2)
        XCTAssertTrue(behavior.optionAsAlt)
        XCTAssertEqual(behavior.scrollMultiplier, 1.5)
        XCTAssertEqual(behavior.backgroundAlpha, 1)
        XCTAssertTrue(behavior.isBackgroundSolid)
    }

    func test_underlineCursor_emitsGhosttyUnderline() {
        let text = GhosttyConfigWriter.configText(for: nil, behavior: TerminalBehavior(cursorStyle: .underline))
        XCTAssertTrue(text.contains("cursor-style = underline\n"))
    }
}
