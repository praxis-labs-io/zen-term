import AppKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@MainActor
@Suite(.serialized, .leakChecked, ReducedMotion())
final class RepoPickerStatusRefreshTests {
    private static let rowCount = 30
    private static let repoIndices = [0, 14, 29]

    private let git = FakeRunner.install()
    private let entries: [Workspace]

    init() {
        GitRepoStatus.resetForTesting()
        git.reply(["git", "--no-optional-locks", "status", "--porcelain=v2", "--branch"])
        git.reply(["git", "worktree", "list", "--porcelain", "-z"])
        let root = URL(fileURLWithPath: "/zenterm-status-refresh", isDirectory: true)
        entries = (0..<Self.rowCount).map { [git] index in
            let path = root.appendingPathComponent("w\(index)", isDirectory: true)
            if Self.repoIndices.contains(index) { git.repo(at: path) }
            return Workspace(title: "Workspace \(index)", path: path, tabs: [], env: [:])
        }
    }

    isolated deinit {
        MachineCommand.runOverrideForTesting = nil
        GitRepoStatus.resetForTesting()
    }

    private func present(_ overlay: RepoPickerOverlay) -> NSView {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        overlay.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(overlay)
        NSLayoutConstraint.activate([
            overlay.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            overlay.topAnchor.constraint(equalTo: container.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        overlay.animateIn()
        container.layoutSubtreeIfNeeded()
        return container
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func searchField(in overlay: PaletteOverlay) throws -> NSTextField {
        try #require(descendants(of: overlay).compactMap { $0 as? NSTextField }.first { $0.delegate === overlay })
    }

    private func workspaceRows(in overlay: RepoPickerOverlay) -> [WorkspacePickerRowView] {
        overlay.rowViews.compactMap { $0 as? WorkspacePickerRowView }
    }

    private func branches(in overlay: RepoPickerOverlay) -> [String: String] {
        Dictionary(
            workspaceRows(in: overlay).filter { !$0.detail.isEmpty }.map { ($0.title, $0.detail) },
            uniquingKeysWith: { first, _ in first })
    }

    private func waitForEveryStatus(in overlay: RepoPickerOverlay, showing expected: [String: String]) async {
        await waitUntil("every status probe to land and the listed repos to show their branch") {
            entries.allSatisfy {
                GitRepoStatus.known($0.path, on: .thisMac) != nil
                    && GitRepoStatus.worktrees($0.path, on: .thisMac) != nil
            }
                && Self.repoIndices.allSatisfy { GitRepoStatus.churn(entries[$0].path, on: .thisMac) != nil }
                && branches(in: overlay) == expected
        }
        await withCheckedContinuation { drained in OperationQueue.main.addOperation { drained.resume() } }
    }

    private var everyBranch: [String: String] {
        Dictionary(uniqueKeysWithValues: Self.repoIndices.map { ("Workspace \($0)", "main") })
    }

    @Test func aStatusRefresh_fillsInBranches_andKeepsTheSelection() async throws {
        let overlay = RepoPickerOverlay(
            entries: entries, onChoose: { _, _ in }, onAddWorkspace: {}, onDismiss: {})
        let container = present(overlay)
        let field = try searchField(in: overlay)
        for _ in 0..<22 {
            _ = overlay.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:)))
        }
        let held = overlay.rowViews[overlay.selected]
        let views = overlay.rowViews
        #expect((held as? WorkspacePickerRowView)?.title == "Workspace 20")
        #expect(branches(in: overlay) == [:], "no probe has landed before the run loop turns")

        await waitForEveryStatus(in: overlay, showing: everyBranch)

        #expect(overlay.rowViews[overlay.selected] === held, "the selection left its row")
        #expect(held.isSelected)
        #expect(overlay.rowViews.filter(\.isSelected).count == 1)
        #expect(
            overlay.rowViews.map(ObjectIdentifier.init) == views.map(ObjectIdentifier.init),
            "a status refresh replaced or moved a row")
        withExtendedLifetime(container) {}
    }

    @Test func aStatusRefresh_rendersOnlyTheRowsWhoseStatusChanged() async throws {
        let overlay = RepoPickerOverlay(
            entries: entries, onChoose: { _, _ in }, onAddWorkspace: {}, onDismiss: {})
        let container = present(overlay)

        await waitForEveryStatus(in: overlay, showing: everyBranch)

        let renders = workspaceRows(in: overlay).map(\.statusRendersForTesting)
        for (index, count) in renders.enumerated() where !Self.repoIndices.contains(index) {
            #expect(count == 1, "Workspace \(index) is no repo, so no probe changes what it shows")
        }
        for index in Self.repoIndices {
            #expect(renders[index] == 2, "Workspace \(index) renders once more, when its branch lands")
        }
        withExtendedLifetime(container) {}
    }

    @Test func aStatusRefresh_keepsADefaultSelectionOnItsRow() async throws {
        let overlay = RepoPickerOverlay(
            entries: entries, onChoose: { _, _ in }, onAddWorkspace: {}, onDismiss: {})
        let container = present(overlay)
        let held = try #require(overlay.rowViews[overlay.selected] as? SelectableRowView)

        await waitForEveryStatus(in: overlay, showing: everyBranch)

        #expect(overlay.rowViews[overlay.selected] === held, "the selection left its row")
        #expect(held.isSelected)
        withExtendedLifetime(container) {}
    }

    @Test func aRefreshWithNoQuery_leavesTheListWhereItIsScrolled() throws {
        let overlay = RepoPickerOverlay(
            entries: entries, onChoose: { _, _ in }, onAddWorkspace: {}, onDismiss: {})
        let container = present(overlay)
        let window = HostWindow(contentRect: container.frame)
        window.contentView?.addSubview(container)
        let list = try #require(overlay.rowViews.first?.enclosingScrollView?.contentView)
        list.scroll(to: NSPoint(x: 0, y: 200))

        overlay.refreshOpen(
            [
                RunningWorkspace(
                    window: 1, id: WorkspaceID(raw: 1), name: "new", folder: entries[29].path, isWorktree: false,
                    removedWorktreeName: nil)
            ], elsewhere: [], current: WorkspaceID(raw: 1))
        container.layoutSubtreeIfNeeded()

        #expect(list.bounds.minY == 200)
        #expect((overlay.rowViews[overlay.selected] as? ListRow)?.title == "New Workspace")
        withExtendedLifetime(window) {}
    }

    @Test func aStatusRefresh_keepsTheFilterAndItsSelection() async throws {
        let overlay = RepoPickerOverlay(
            entries: entries, onChoose: { _, _ in }, onAddWorkspace: {}, onDismiss: {})
        let container = present(overlay)
        let field = try searchField(in: overlay)
        field.stringValue = "Workspace 1"
        overlay.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        _ = overlay.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:)))
        _ = overlay.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:)))
        let held = overlay.rowViews[overlay.selected]
        let views = overlay.rowViews
        let labels = workspaceRows(in: overlay).map(\.title)
        #expect(labels.count < Self.rowCount, "the query filtered nothing out")
        #expect(labels.contains("Workspace 14"))
        #expect(held is WorkspacePickerRowView)

        await waitForEveryStatus(in: overlay, showing: ["Workspace 14": "main"])

        #expect(workspaceRows(in: overlay).map(\.title) == labels, "a status refresh dropped the filter")
        #expect(
            overlay.rowViews.map(ObjectIdentifier.init) == views.map(ObjectIdentifier.init),
            "a status refresh replaced or moved a row")
        #expect(overlay.rowViews[overlay.selected] === held, "the selection left its row")
        #expect(held.isSelected)
        withExtendedLifetime(container) {}
    }

    @Test func anotherMachinesOpenWorkspace_isNeverProbedWithThisMacsGit() {
        let here = URL(fileURLWithPath: "/zenterm-status-refresh/here", isDirectory: true)
        let there = URL(fileURLWithPath: "/zenterm-status-refresh/there", isDirectory: true)
        var onAir = RunningWorkspace(
            window: 2, id: WorkspaceID(raw: 2), name: "there", folder: there, isWorktree: false,
            removedWorktreeName: nil)
        onAir.machine = "air"
        let local = RunningWorkspace(
            window: 1, id: WorkspaceID(raw: 1), name: "here", folder: here, isWorktree: false,
            removedWorktreeName: nil)

        let overlay = RepoPickerOverlay(
            entries: [], open: [local], elsewhere: [onAir], onChoose: { _, _ in }, onAddWorkspace: {}, onDismiss: {})

        #expect(overlay.churnProbed == [here.standardizedFileURL])
    }
}
