import AppKit
import TerminalKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct NewWorktreeOverlayThemeTests {
    @Test func reapplyTheme_keepsTheTypedBranch() throws {
        let original = Theme.current
        defer { Theme.setCurrentForTesting(original) }
        let overlay = NewWorktreeOverlay(
            workspace: Workspace(
                title: "ZenTerm", path: FileManager.default.temporaryDirectory, tabs: [], env: [:],
                carry: ["node_modules"]),
            options: WorktreeStore.CreateOptions(
                branches: [], defaultBase: "origin/main", currentBranch: "main", holders: [:]),
            onSubmit: { _ in }, onCancel: {}, onDismiss: {})
        let branchField = try #require(
            descendants(of: overlay).compactMap { $0 as? FieldBox }.first { $0.placeholder == "feature/name" })
        branchField.setText("feature/zen-473")

        var recolored = original.terminal
        recolored.background = TerminalColor(
            red: 255 - recolored.background.red, green: 255 - recolored.background.green,
            blue: 255 - recolored.background.blue)
        Theme.setCurrentForTesting(AppTheme(terminal: recolored))
        overlay.reapplyThemeTree()

        #expect(branchField.text == "feature/zen-473", "the typed branch survives the recolor")
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}
