import Foundation
import TerminalKit
import XCTest
import ZenTermCore

@testable import ZenTerm

final class ThemeCatalogTests: XCTestCase {
    private var tempRoots: [URL] = []

    override func tearDownWithError() throws {
        for dir in tempRoots { try? FileManager.default.removeItem(at: dir) }
        tempRoots = []
    }

    private func makeTempRoot() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "zt-catalog-\(ProcessInfo.processInfo.globallyUniqueString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempRoots.append(dir)
        return dir
    }

    func test_entries_areTheBundledCatalog_whenTheUserDirIsEmpty() throws {
        let root = try makeTempRoot()
        let entries = ThemeCatalog.entries(configRoot: root)
        XCTAssertEqual(Set(entries.map(\.name)), Set(ThemeCatalog.bundled.map(\.token)))
        XCTAssertTrue(entries.allSatisfy { $0.source == .bundled })
        XCTAssertEqual(entries.first?.name, ThemeCatalog.defaultThemeName)
        XCTAssertEqual(entries.prefix(2).map(\.name), ThemeCatalog.ownThemeNames)
        let rest = entries.dropFirst(2).map(\.displayName)
        XCTAssertEqual(
            rest,
            rest.sorted {
                $0.localizedStandardCompare($1) == .orderedAscending
            })
    }

    private func writeUserTheme(_ name: String, _ text: String = "background = 000000\n", in root: URL) throws {
        let themes = root.appendingPathComponent("themes")
        try FileManager.default.createDirectory(at: themes, withIntermediateDirectories: true)
        try text.write(to: themes.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    private func notes(of entries: [ThemeEntry]) -> [String: String?] {
        let items = SettingsAppearanceSection.themeItems(entries, selected: 0)
        return Dictionary(uniqueKeysWithValues: items.map { ($0.title, $0.note) })
    }

    func test_userThemes_areLabeledByTheBackgroundTheAppDraws() async throws {
        let root = try makeTempRoot()
        try writeUserTheme("a-light", "background = #fafafa\n", in: root)
        try writeUserTheme("a-dark", "background = #101010\n", in: root)
        try writeUserTheme("no-background", "foreground = #101010\n", in: root)
        try writeUserTheme("unreadable", in: root)
        try Data([0xFF, 0xFE, 0xFF]).write(to: root.appendingPathComponent("themes/unreadable"))

        let labeled = await ThemeCatalog.readingLightness(
            of: ThemeCatalog.entries(configRoot: root), configRoot: root)

        let notes = notes(of: labeled)
        XCTAssertEqual(notes["a-light"], "Light")
        XCTAssertEqual(notes["a-dark"], "Dark")
        for name in ["no-background", "unreadable"] {
            var general = GeneralConfig.builtIn
            general.themeName = name
            let drawn = ConfigLoader.loadAppTheme(configRoot: root, general: general).terminal.background
            XCTAssertEqual(notes[name], drawn.isDark() ? "Dark" : "Light", name)
        }
    }

    func test_userThemes_haveNoLabelUntilTheirFilesAreRead() throws {
        let root = try makeTempRoot()
        try writeUserTheme("my-theme", in: root)
        XCTAssertEqual(notes(of: ThemeCatalog.entries(configRoot: root))["my-theme"], .some(nil))
    }

    func test_readingLightness_keepsEveryThemeAtItsIndex() async throws {
        let root = try makeTempRoot()
        try writeUserTheme("my-theme", "background = #fafafa\n", in: root)
        try writeUserTheme(ThemeCatalog.defaultThemeName, in: root)
        let entries = ThemeCatalog.entries(configRoot: root)
        let labeled = await ThemeCatalog.readingLightness(of: entries, configRoot: root)
        XCTAssertEqual(labeled.map(\.name), entries.map(\.name))
        XCTAssertTrue(labeled.allSatisfy { $0.isDark != nil })
    }

    func test_zenTermsOwnThemes_leadTheListInAGroupOfTheirOwn_zenInkFirst() throws {
        let items = SettingsAppearanceSection.themeItems(
            ThemeCatalog.entries(configRoot: try makeTempRoot()), selected: 0)
        XCTAssertEqual(items.prefix(2).map(\.title), ["Zen Ink", "Zen Paper"])
        XCTAssertEqual(items.prefix(2).map(\.group), ["ZenTerm", "ZenTerm"])
        XCTAssertEqual(Set(items.dropFirst(2).map(\.group)), ["Bundled"])
    }

    func test_aUserFileNamedForTheDefault_staysFirstUnderZenTerm() throws {
        let root = try makeTempRoot()
        try writeUserTheme(ThemeCatalog.defaultThemeName, in: root)
        try writeUserTheme("my-theme", in: root)
        let entries = ThemeCatalog.entries(configRoot: root)
        let items = SettingsAppearanceSection.themeItems(entries, selected: 0)

        XCTAssertEqual(entries.first?.name, ThemeCatalog.defaultThemeName)
        XCTAssertEqual(entries.first?.source, .user)
        XCTAssertEqual(entries.filter { $0.name == ThemeCatalog.defaultThemeName }.count, 1)
        XCTAssertEqual(items.first?.group, "ZenTerm")
        XCTAssertEqual(items.last?.group, "Your themes")
    }

    func test_userFile_shadowsBundledName_asUserSource() throws {
        let root = try makeTempRoot()
        let themes = root.appendingPathComponent("themes")
        try FileManager.default.createDirectory(at: themes, withIntermediateDirectories: true)
        try "background = 000000\nforeground = ffffff\n".write(
            to: themes.appendingPathComponent("catppuccin-mocha"), atomically: true, encoding: .utf8)

        let entries = ThemeCatalog.entries(configRoot: root)
        let matches = entries.filter { $0.name == "catppuccin-mocha" }
        XCTAssertEqual(matches.count, 1)
        XCTAssertEqual(matches.first?.source, .user)
    }

    func test_userSubdirectory_isNotListedAsATheme() throws {
        let root = try makeTempRoot()
        let themes = root.appendingPathComponent("themes")
        try FileManager.default.createDirectory(at: themes, withIntermediateDirectories: true)
        try "background = 000000\n".write(
            to: themes.appendingPathComponent("my-theme"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(
            at: themes.appendingPathComponent("a-folder"), withIntermediateDirectories: true)

        let entries = ThemeCatalog.entries(configRoot: root)
        XCTAssertTrue(entries.contains { $0.source == .user && $0.name == "my-theme" })
        XCTAssertFalse(entries.contains { $0.name == "a-folder" })
    }

    private func bundledText(_ token: String) throws -> String {
        let url = try XCTUnwrap(ThemeCatalog.bundledURL(for: token), "missing bundled theme \(token)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func readBundled(_ token: String) throws -> AppTheme {
        readTheme(text: try bundledText(token), accent: nil).theme
    }

    func test_everyBundledTheme_declaresTheLightnessItsBackgroundReports() throws {
        for entry in ThemeCatalog.bundled {
            XCTAssertEqual(entry.isDark, try readBundled(entry.token).chrome.isDark, entry.token)
        }
    }

    func test_everyBundledTheme_setsEveryColorItShips() throws {
        let keys = ["background", "foreground", "selection-background"]
        let magenta = keys.map { "\($0) = #ff00ff\n" } + (0..<16).map { "palette = \($0)=#ff00ff\n" }
        for entry in ThemeCatalog.bundled {
            let text = try bundledText(entry.token)
            XCTAssertEqual(
                readTheme(text: magenta.joined() + text, accent: nil), readTheme(text: text, accent: nil),
                "\(entry.token) leaves a color to the app's default")
        }
    }

    func test_theRosePines_carryTheirOwnUpstreamValues() throws {
        let main = try readBundled("rose-pine").terminal
        let moon = try readBundled("rose-pine-moon").terminal
        let zen = try readBundled("rose-pine-zen").terminal

        XCTAssertEqual(main.background.hex(), "#191724")
        XCTAssertEqual(main.palette[2].hex(), "#31748f")
        XCTAssertEqual(moon.background.hex(), "#232136")
        XCTAssertEqual(moon.palette[2].hex(), "#3e8fb0")
        XCTAssertEqual(zen.background, main.background)
        XCTAssertEqual(zen.palette, moon.palette)
    }

    func test_bundledDefault_isTheThemeTheAppFallsBackTo() throws {
        XCTAssertEqual(try readBundled(ThemeCatalog.defaultThemeName), Theme.builtIn)
    }
}
