import TerminalKit
import WorktreeKit
import XCTest

@testable import ZenTerm

final class ReferenceConfigTests: XCTestCase {
    private var docsConfig: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("docs/config", isDirectory: true)
    }

    func test_referenceConfig_hasEditorModelines() throws {
        let reference = docsConfig.appendingPathComponent("config")
        let contents = try String(contentsOf: reference, encoding: .utf8)

        XCTAssertTrue(contents.hasPrefix("# -*- mode: conf-unix -*-\n# vim: set filetype=conf:\n"))
    }

    func test_referenceConfig_isAllCommented_yieldingBuiltIn() {
        XCTAssertEqual(ConfigLoader.loadGeneralConfig(configRoot: docsConfig), .builtIn)
    }

    func test_referenceWorkspaces_hasEditorModelines() throws {
        let reference = docsConfig.appendingPathComponent("workspaces")
        let contents = try String(contentsOf: reference, encoding: .utf8)

        XCTAssertTrue(
            contents.hasPrefix(
                "# -*- mode: conf-unix -*-\n# vim: set filetype=dosini commentstring=#\\ %s:\n\n"))
    }

    func test_referenceWorkspaces_isAllCommented_yieldingEmpty() {
        XCTAssertEqual(WorkspacesParser.load(from: docsConfig), [])
    }

    func test_referenceTheme_matchesBuiltInDefault() {
        var general = GeneralConfig.builtIn
        general.themeName = ThemeCatalog.defaultThemeName
        let terminal = ConfigLoader.loadAppTheme(configRoot: docsConfig, general: general).terminal
        let expected = Theme.zenInk
        XCTAssertEqual(terminal.background, expected.background)
        XCTAssertEqual(terminal.foreground, expected.foreground)
        XCTAssertEqual(terminal.cursor, expected.cursor)
        XCTAssertEqual(terminal.selectionBackground, expected.selectionBackground)
        XCTAssertEqual(terminal.ansi, expected.ansi)
    }

    func test_referenceTheme_picksTheSameAccentAsTheBundledDefault() throws {
        let reference = docsConfig.appendingPathComponent("themes").appendingPathComponent(
            ThemeCatalog.defaultThemeName)
        XCTAssertEqual(
            GhosttyThemeParser.accentSlot(in: try String(contentsOf: reference, encoding: .utf8)),
            Theme.zenInkAccent)
    }

    func test_referenceTheme_namesTheSameColorschemeAsTheBundledDefault() throws {
        let bundled = try XCTUnwrap(ThemeCatalog.bundledURL(for: ThemeCatalog.defaultThemeName))
        let reference =
            docsConfig
            .appendingPathComponent("themes")
            .appendingPathComponent(ThemeCatalog.defaultThemeName)

        XCTAssertEqual(
            ThemePublisher.nvimColorscheme(inThemeAt: reference),
            ThemePublisher.nvimColorscheme(inThemeAt: bundled))
    }
}
