import AppKit
import TerminalKit
import XCTest

@testable import ZenTerm

final class ReapplyThemeTests: WindowTestCase {
    private var originalTheme: AppTheme!
    private var tempRoots: [URL] = []
    private var originalConfig: GeneralConfig!

    override func setUp() {
        super.setUp()
        originalTheme = Theme.current
        originalConfig = GeneralConfig.current
        GeneralConfig.setCurrentForTesting(.builtIn)
    }

    override func tearDownWithError() throws {
        Theme.setCurrentForTesting(originalTheme)
        GeneralConfig.setCurrentForTesting(originalConfig)
        for dir in tempRoots { try? FileManager.default.removeItem(at: dir) }
        tempRoots = []
        try super.tearDownWithError()
    }

    private func makeAlternateTheme() throws -> AppTheme {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-reapply-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempRoots.append(dir)
        try """
        background = #010101
        foreground = #fefefe
        palette = 1=#ff0000
        palette = 5=#00ff00
        # The accent slot, named from the constant rather than pinned: this fixture used to
        # move palette 5 because that was the accent, and went blind when the default moved.
        palette = \(AccentSlot.themeDefault.ansiIndex)=#00ffff
        """.write(to: dir.appendingPathComponent("theme"), atomically: true, encoding: .utf8)
        return ConfigLoader.loadAppTheme(configRoot: dir, general: .builtIn)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.borderless], backing: .buffered, defer: false)
        return window
    }

    func test_reapplyTheme_keepsAnAgentRowsFullMessageForVoiceOver() throws {
        let row = SidebarAgentRow {}
        let message = "Finished the migration. Two tests still need a look."
        row.render(
            SidebarAgentItem(
                id: SurfaceID(raw: 1), state: .idle, summary: "claude", detail: "zen-term", message: message))
        let label = "claude, \(message)"
        XCTAssertEqual(row.accessibilityLabel(), label)
        let inkBefore = Theme.current.chrome.ink(.normal)

        Theme.setCurrentForTesting(try makeAlternateTheme())
        XCTAssertNotEqual(
            Theme.current.chrome.ink(.normal), inkBefore, "premise: the theme change recolors the summary")
        row.reapplyThemeTree()

        XCTAssertEqual(row.accessibilityLabel(), label, "the theme change cut the label to the title")
    }

    private final class FakeSettingsSection: SettingsSection {
        var navTitle: String { "Fake" }
        var onExitToNav: (() -> Void)?
        var onClose: (() -> Void)?
        let resetButton = AppButton(title: "Reset All to Defaults", variant: .muted)
        private(set) var sectionWillHideCallCount = 0
        private(set) var reapplyThemeCallCount = 0

        func makeDetailView() -> NSView { resetButton }
        func detailStops() -> [NSView] { [resetButton] }
        func sectionWillHide() { sectionWillHideCallCount += 1 }
        func reapplyTheme() { reapplyThemeCallCount += 1 }
    }

    func test_reapplyTheme_doesNotCallSectionWillHide() throws {
        let section = FakeSettingsSection()
        let overlay = SettingsOverlay(
            sections: [section], capturer: nil,
            onClose: {})
        overlay.translatesAutoresizingMaskIntoConstraints = true
        let window = makeWindow()
        window.contentView?.addSubview(overlay)
        overlay.frame = NSRect(x: 0, y: 0, width: 620, height: 460)

        let callsBefore = section.sectionWillHideCallCount

        Theme.setCurrentForTesting(try makeAlternateTheme())
        overlay.reapplyThemeTree()

        XCTAssertEqual(section.sectionWillHideCallCount, callsBefore)
    }

    func test_reapplyTheme_reachesEveryHiddenSection() throws {
        let visible = FakeSettingsSection()
        let hidden = FakeSettingsSection()
        let overlay = SettingsOverlay(
            sections: [visible, hidden], capturer: nil,
            onClose: {})
        overlay.translatesAutoresizingMaskIntoConstraints = true
        let window = makeWindow()
        window.contentView?.addSubview(overlay)
        overlay.frame = NSRect(x: 0, y: 0, width: 620, height: 460)

        Theme.setCurrentForTesting(try makeAlternateTheme())
        overlay.reapplyThemeTree()

        XCTAssertEqual(hidden.reapplyThemeCallCount, 1)
        XCTAssertEqual(hidden.sectionWillHideCallCount, 0)
    }
}
