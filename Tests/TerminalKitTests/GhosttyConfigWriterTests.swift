import XCTest

@testable import TerminalKit

final class GhosttyConfigWriterTests: XCTestCase {
    private let theme = TerminalTheme(
        fontName: "JetBrainsMono Nerd Font Mono",
        fontSize: 14,
        background: TerminalColor(red: 0x19, green: 0x17, blue: 0x24),
        foreground: TerminalColor(red: 0xE0, green: 0xDE, blue: 0xF4),
        cursor: TerminalColor(red: 0xEA, green: 0x9A, blue: 0x97),
        selectionBackground: TerminalColor(red: 0x39, green: 0x35, blue: 0x52),
        ansi: (0..<16).map { TerminalColor(red: UInt8($0), green: UInt8($0), blue: UInt8($0)) }
    )

    func test_themeColorsAndFontEmitted() {
        let text = GhosttyConfigWriter.configText(for: theme)
        XCTAssertTrue(text.contains("font-family = JetBrainsMono Nerd Font Mono\n"))
        XCTAssertTrue(text.contains("font-size = 14.0\n"))
        XCTAssertTrue(text.contains("background = #191724\n"))
        XCTAssertTrue(text.contains("foreground = #e0def4\n"))
        XCTAssertTrue(text.contains("cursor-color = #ea9a97\n"))
        XCTAssertTrue(text.contains("selection-background = #393552\n"))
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

    func test_noShader_emitsNeitherShaderKey() {
        let text = GhosttyConfigWriter.configText(for: theme, behavior: TerminalBehavior())
        XCTAssertFalse(text.contains("custom-shader"))
        XCTAssertFalse(text.contains("custom-shader-animation"))
    }

    func test_cursorShaderEmitsGhosttyKeyWithAnimation() {
        let behavior = TerminalBehavior(cursorShader: "/a/cursor_warp.glsl")
        let text = GhosttyConfigWriter.configText(for: theme, behavior: behavior)
        XCTAssertTrue(text.contains("custom-shader = /a/cursor_warp.glsl\n"))
        XCTAssertTrue(text.contains("custom-shader-animation = true\n"))
    }

    func test_alwaysAnimation_emitsAlways_soABlurredSurfaceKeepsAnimating() {
        let behavior = TerminalBehavior(cursorShader: "/a/cursor_warp.glsl")
        let text = GhosttyConfigWriter.configText(
            for: theme, behavior: behavior, shaderAnimation: .always)
        XCTAssertTrue(text.contains("custom-shader-animation = always\n"))
        XCTAssertFalse(text.contains("custom-shader-animation = true\n"))
    }

    func test_variantConfig_writesItsOwnFile_leavingTheAppGlobalOneIntact() throws {
        let behavior = TerminalBehavior(cursorShader: "/a/cursor_warp.glsl")
        let shared = try XCTUnwrap(GhosttyConfigWriter.writeConfig(for: theme, behavior: behavior))
        let perSurface = try XCTUnwrap(
            GhosttyConfigWriter.writeConfig(
                for: theme, behavior: behavior, shaderAnimation: .always, variant: "surface"))
        XCTAssertNotEqual(shared, perSurface)
        let sharedText = try String(contentsOfFile: shared, encoding: .utf8)
        XCTAssertTrue(sharedText.contains("custom-shader-animation = true\n"))
    }

    func test_strippedShader_emitsNoShaderKeys_soAnUnfocusedSurfaceCannotSmear() {
        var unshaded = TerminalBehavior(cursorShader: "/a/cursor_warp.glsl")
        unshaded.cursorShader = nil
        let text = GhosttyConfigWriter.configText(for: theme, behavior: unshaded)
        XCTAssertFalse(text.contains("custom-shader"))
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
