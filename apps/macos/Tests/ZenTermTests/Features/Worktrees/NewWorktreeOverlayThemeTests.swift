import AppKit
import TerminalKit
import Testing
import WorktreeKit
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .scopedAppConfig)
@MainActor
struct NewWorktreeOverlayThemeTests {
    @Test func reapplyTheme_keepsTheTypedBranch() throws {
        let original = Theme.current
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

        let recolored = readTheme(text: "background = #faf8f0\nforeground = #14141e", accent: nil).theme
        #expect(recolored != original)
        AppConfig.state.theme = recolored
        overlay.reapplyThemeTree()

        #expect(branchField.text == "feature/zen-473", "the typed branch survives the recolor")
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}
