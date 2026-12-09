import AppKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class ReapplyThemeTests {
    private let originalTheme = Theme.current
    private let originalConfig = GeneralConfig.current
    private var tempRoots: [URL] = []

    init() {
        GeneralConfig.setCurrentForTesting(.builtIn)
    }

    isolated deinit {
        Theme.setCurrentForTesting(originalTheme)
        GeneralConfig.setCurrentForTesting(originalConfig)
        for dir in tempRoots { try? FileManager.default.removeItem(at: dir) }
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

    @Test func reapplyTheme_keepsAnAgentRowsFullMessageForVoiceOver() throws {
        let row = SidebarAgentRow {}
        let message = "Finished the migration. Two tests still need a look."
        row.render(
            SidebarAgentItem(
                id: SurfaceID(raw: 1), state: .idle, summary: "claude", detail: "zen-term", message: message))
        let label = "claude, \(message)"
        #expect(row.accessibilityLabel() == label)
        let inkBefore = Theme.current.chrome.ink(.normal)

        Theme.setCurrentForTesting(try makeAlternateTheme())
        #expect(Theme.current.chrome.ink(.normal) != inkBefore, "premise: the theme change recolors the summary")
        row.reapplyThemeTree()

        #expect(row.accessibilityLabel() == label, "the theme change cut the label to the title")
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

    private func makeOverlay(_ sections: [SettingsSection]) -> SettingsOverlay {
        let overlay = SettingsOverlay(sections: sections, capturer: nil, onClose: {})
        overlay.translatesAutoresizingMaskIntoConstraints = true
        overlay.frame = NSRect(x: 0, y: 0, width: 620, height: 460)
        return overlay
    }

    @Test func reapplyTheme_doesNotCallSectionWillHide() throws {
        let section = FakeSettingsSection()
        let overlay = makeOverlay([section])
        let callsBefore = section.sectionWillHideCallCount

        Theme.setCurrentForTesting(try makeAlternateTheme())
        overlay.reapplyThemeTree()

        #expect(section.sectionWillHideCallCount == callsBefore)
    }

    @Test func reapplyTheme_reachesEveryHiddenSection() throws {
        let visible = FakeSettingsSection()
        let hidden = FakeSettingsSection()
        let overlay = makeOverlay([visible, hidden])

        Theme.setCurrentForTesting(try makeAlternateTheme())
        overlay.reapplyThemeTree()

        #expect(hidden.reapplyThemeCallCount == 1)
        #expect(hidden.sectionWillHideCallCount == 0)
    }
}
