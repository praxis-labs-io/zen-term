import TerminalKit
import XCTest
import ZenTermCore

@testable import ZenTerm

final class ThemePublisherTests: XCTestCase {
    private var tempRoots: [URL] = []

    override func tearDownWithError() throws {
        for dir in tempRoots { try? FileManager.default.removeItem(at: dir) }
        tempRoots = []
        try super.tearDownWithError()
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-publisher-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("themes", isDirectory: true), withIntermediateDirectories: true)
        tempRoots.append(root)
        return root
    }

    private func theme(background: String) -> AppTheme {
        readTheme(text: "background = \(background)\nforeground = #112233", accent: nil).theme
    }

    func test_anAbsentThemeKey_publishesTheDefaultToken() {
        let payload = ThemePublisher.payload(for: theme(background: "#000000"), themeName: nil)

        XCTAssertEqual(payload.name, ThemeCatalog.defaultThemeName)
    }

    func test_aNamedTheme_publishesThatToken() {
        let payload = ThemePublisher.payload(
            for: theme(background: "#000000"), themeName: "nord")

        XCTAssertEqual(payload.name, "nord")
    }

    func test_dark_followsTheResolvedBackground() {
        let dark = ThemePublisher.payload(
            for: theme(background: "#191724"), themeName: "rose-pine")
        let light = ThemePublisher.payload(
            for: theme(background: "#faf4ed"), themeName: "rose-pine-dawn")

        XCTAssertTrue(dark.dark)
        XCTAssertFalse(light.dark, "a light theme has to flip `background` in the editor too")
    }

    func test_colors_areHashPrefixedSixDigitHex() {
        let payload = ThemePublisher.payload(
            for: theme(background: "#2e3440"), themeName: "nord")

        XCTAssertEqual(payload.background, "#2e3440")
        XCTAssertEqual(payload.ansi.count, 16)
        for hex in [payload.foreground, payload.cursor, payload.selectionBackground, payload.accent]
            + payload.ansi
        {
            XCTAssertEqual(
                hex.count, 7, "\(hex) is not #rrggbb")
            XCTAssertTrue(hex.hasPrefix("#"), "\(hex) is not #rrggbb")
        }
    }

    func test_aThemeFileNamingAColorscheme_publishesIt() throws {
        let root = try makeRoot()
        let url = root.appendingPathComponent("themes/my-theme")
        try "background = #101010\nnvim-colorscheme = kanagawa-dragon\n"
            .write(to: url, atomically: true, encoding: .utf8)

        let payload = ThemePublisher.resolvingColorscheme(
            ThemePublisher.payload(
                for: theme(background: "#101010"),
                themeName: "my-theme"),
            configRoot: root, themeName: "my-theme")

        XCTAssertEqual(payload.nvimColorscheme, "kanagawa-dragon")
    }

    func test_aThemeFileNamingNone_publishesNil() throws {
        let root = try makeRoot()
        let url = root.appendingPathComponent("themes/my-theme")
        try "background = #101010\n".write(to: url, atomically: true, encoding: .utf8)

        let payload = ThemePublisher.resolvingColorscheme(
            ThemePublisher.payload(
                for: theme(background: "#101010"),
                themeName: "my-theme"),
            configRoot: root, themeName: "my-theme")

        XCTAssertNil(payload.nvimColorscheme)
    }

    func test_aKeyWithAnEmptyValue_publishesNil() throws {
        let root = try makeRoot()
        try "nvim-colorscheme =   \n".write(
            to: root.appendingPathComponent("themes/my-theme"), atomically: true, encoding: .utf8)

        XCTAssertNil(
            ThemePublisher.nvimColorscheme(inThemeAt: root.appendingPathComponent("themes/my-theme")))
    }

    func test_aCommentedKey_isIgnored() throws {
        let root = try makeRoot()
        try "# nvim-colorscheme = nope\nbackground = #101010\n".write(
            to: root.appendingPathComponent("themes/my-theme"), atomically: true, encoding: .utf8)

        XCTAssertNil(
            ThemePublisher.nvimColorscheme(inThemeAt: root.appendingPathComponent("themes/my-theme")))
    }

    func test_everyBundledTheme_namesAColorscheme() throws {
        for entry in ThemeCatalog.bundled {
            let url = try XCTUnwrap(ThemeCatalog.bundledURL(for: entry.token), "missing \(entry.token)")
            XCTAssertNotNil(
                ThemePublisher.nvimColorscheme(inThemeAt: url), "\(entry.token) names no colorscheme")
        }
    }

    @MainActor
    func test_publish_leavesAReadableFileWhereTheReaderLooks() throws {
        let root = try makeRoot()
        let url = root.appendingPathComponent("state/theme.json")
        var config = GeneralConfig.builtIn
        config.themeName = "nord"

        ThemePublisher.publish(
            theme: theme(background: "#2e3440"), general: config,
            configRoot: root, to: url)
        ThemePublisher.waitForPendingWritesForTesting()

        let json = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: try Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(json["name"] as? String, "nord")
        XCTAssertEqual(json["background"] as? String, "#2e3440")
        XCTAssertEqual(json["nvimColorscheme"] as? String, "nord", "resolved from the bundled file")
    }

    func test_theEncodedPayload_carriesTheContractsKeys() throws {
        let payload = ThemePublisher.resolvingColorscheme(
            ThemePublisher.payload(
                for: theme(background: "#2e3440"),
                themeName: "nord"),
            configRoot: try makeRoot(), themeName: "nord")

        let data = try JSONEncoder().encode(payload)
        let json = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(
            Set(json.keys),
            [
                "name", "dark", "nvimColorscheme", "background", "foreground", "cursor",
                "selectionBackground", "accent", "ansi",
            ])
        XCTAssertEqual(json["nvimColorscheme"] as? String, "nord", "the bundled file's key")
    }
}
