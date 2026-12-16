import AppKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.serialized, .leakChecked, .reducedMotion, .fakeRunner, .scopedAppConfig)
final class RepoPickerSelectionTests {
    private let root = URL(fileURLWithPath: "/zenterm-picker-selection", isDirectory: true)
    private var chosen: [String] = []
    private var switched: [WorkspaceID] = []

    init() { GitRepoStatus.resetForTesting() }

    isolated deinit { GitRepoStatus.resetForTesting() }

    @Test func thePicker_opensWithNothingSelected_andItsKeysDoNothing() {
        let overlay = picker()

        #expect(selectedTitles(in: overlay) == [])
        #expect(overlay.barHintsForTesting == [])
        #expect(overlay.createTarget == nil)

        #expect(send(#selector(NSResponder.insertNewline(_:)), to: overlay))
        #expect(send(#selector(NSResponder.insertTab(_:)), to: overlay), "Tab stays in the search field")

        #expect(chosen == [])
        #expect(switched == [])
        #expect(selectedTitles(in: overlay) == [])
    }

    @Test(arguments: [#selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:))])
    func theFirstArrow_picksTheLikeliestSwitch(_ arrow: Selector) {
        let overlay = picker()

        send(arrow, to: overlay)

        #expect(selectedTitles(in: overlay) == ["beta"])
    }

    @Test func clearingTheQuery_goesBackToNothingSelected() {
        let overlay = picker()

        type("gamma", into: overlay)
        #expect(selectedTitles(in: overlay) == ["gamma"])

        type("", into: overlay)

        #expect(selectedTitles(in: overlay) == [])
        #expect(overlay.barHintsForTesting == [])
    }

    @Test func aBackgroundRefresh_selectsNothing_whileNothingIsSelected() {
        let overlay = picker()

        refresh(overlay)

        #expect(selectedTitles(in: overlay) == [])
        #expect(overlay.barHintsForTesting == [])
    }

    @Test func aBackgroundRefresh_keepsTheSelectionThePersonMade() {
        let overlay = picker()
        send(#selector(NSResponder.moveDown(_:)), to: overlay)
        send(#selector(NSResponder.moveDown(_:)), to: overlay)
        let held = selectedTitles(in: overlay)

        refresh(overlay)

        #expect(selectedTitles(in: overlay) == held)
    }

    private func refresh(_ overlay: RepoPickerOverlay) {
        let alpha = workspace("alpha").path
        overlay.setWorktrees(
            WorktreeListing(
                commonDir: alpha.appendingPathComponent(".git"),
                worktrees: [
                    Worktree(
                        path: root.appendingPathComponent("trees/one"), branch: "one", head: "0000000",
                        isLocked: false)
                ]), for: alpha)
        overlay.refreshOpen(open, elsewhere: [], current: WorkspaceID(raw: 1))
        overlay.reapplyKeymap()
    }

    private var open: [RunningWorkspace] {
        ["alpha", "beta"].enumerated().map { index, name in
            RunningWorkspace(
                window: 1, id: WorkspaceID(raw: index + 1), name: name, folder: workspace(name).path,
                isWorktree: false, removedWorktreeName: nil)
        }
    }

    private func picker() -> RepoPickerOverlay {
        let overlay = RepoPickerOverlay(
            entries: ["alpha", "beta", "gamma"].map(workspace), open: open, current: WorkspaceID(raw: 1),
            onChoose: { [unowned self] workspace, _ in chosen.append(workspace.title) },
            onSwitch: { [unowned self] in switched.append($0) }, onAddWorkspace: {}, onDismiss: {})
        overlay.translatesAutoresizingMaskIntoConstraints = true
        overlay.frame = NSRect(x: 0, y: 0, width: 560, height: 420)
        return overlay
    }

    private func workspace(_ name: String) -> Workspace {
        Workspace(title: name, path: root.appendingPathComponent(name, isDirectory: true), tabs: [], env: [:])
    }

    private func selectedTitles(in overlay: RepoPickerOverlay) -> [String] {
        overlay.rowViews.filter(\.isSelected).compactMap { ($0 as? ListRow)?.title }
    }

    private func views(in view: NSView) -> [NSView] { view.subviews.flatMap { [$0] + views(in: $0) } }

    private func type(_ query: String, into overlay: RepoPickerOverlay) {
        let field = views(in: overlay).lazy.compactMap { $0 as? NSTextField }.first { $0.delegate is PaletteOverlay }
        field?.stringValue = query
        overlay.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
    }

    @discardableResult
    private func send(_ selector: Selector, to overlay: RepoPickerOverlay) -> Bool {
        overlay.control(NSTextField(), textView: NSTextView(), doCommandBy: selector)
    }
}
