import AppKit
import TerminalKit
import XCTest

@testable import ZenTerm

final class RepoPickerStatusRefreshTests: WindowTestCase {
    private static let rowCount = 30
    private static let repoIndices = [0, 14, 29]

    private var root: URL!
    private var window: NSWindow?
    private var entries: [Workspace] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        Motion.isReduceMotionEnabled = { true }
        GitRepoStatus.resetForTesting()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-status-refresh-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        entries = try (0..<Self.rowCount).map { index in
            let path = root.appendingPathComponent("w\(index)", isDirectory: true)
            if Self.repoIndices.contains(index) { try GitFixture.makeRepo(at: path) }
            return Workspace(title: "Workspace \(index)", path: path, tabs: [], env: [:])
        }
    }

    override func tearDownWithError() throws {
        window = nil
        GitRepoStatus.resetForTesting()
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private func present(_ overlay: RepoPickerOverlay) throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.borderless],
            backing: .buffered, defer: false)
        let container = try XCTUnwrap(window.contentView)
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
        self.window = window
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func searchField(in overlay: PaletteOverlay) throws -> NSTextField {
        try XCTUnwrap(
            descendants(of: overlay).compactMap { $0 as? NSTextField }.first { $0.delegate === overlay })
    }

    private func scrollView(in overlay: PaletteOverlay) throws -> NSScrollView {
        try XCTUnwrap(descendants(of: overlay).compactMap { $0 as? NSScrollView }.first)
    }

    private func workspaceRows(in overlay: RepoPickerOverlay) -> [RepoPickerOverlay.RowView] {
        overlay.rowViews.compactMap { $0 as? RepoPickerOverlay.RowView }
    }

    private func branches(in overlay: RepoPickerOverlay) -> [String: String] {
        Dictionary(
            workspaceRows(in: overlay).filter { !$0.detail.isEmpty }.map { ($0.label, $0.detail) },
            uniquingKeysWith: { first, _ in first })
    }

    private func isInView(_ row: NSView, in scroll: NSScrollView) -> Bool {
        scroll.contentView.bounds.contains(row.convert(row.bounds, to: scroll.contentView))
    }

    private func waitForEveryStatus(in overlay: RepoPickerOverlay, showing expected: [String: String]) {
        waitUntil(
            entries.allSatisfy { GitRepoStatus.known($0.path) != nil }
                && Self.repoIndices.allSatisfy { GitRepoStatus.churn(entries[$0].path) != nil }
                && branches(in: overlay) == expected,
            "every status probe to land and the listed repos to show their branch", timeout: 10)
        let settled = Date().addingTimeInterval(0.3)
        while Date() < settled { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    }

    private var everyBranch: [String: String] {
        Dictionary(uniqueKeysWithValues: Self.repoIndices.map { ("Workspace \($0)", "main") })
    }

    func test_aStatusRefresh_fillsInBranches_andKeepsTheSelectionAndTheScrollPosition() throws {
        let overlay = RepoPickerOverlay(
            entries: entries, onChoose: { _, _ in }, onAddWorkspace: {}, onDismiss: {})
        try present(overlay)
        let field = try searchField(in: overlay)
        for _ in 0..<20 {
            _ = overlay.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:)))
        }
        let scroll = try scrollView(in: overlay)
        let held = overlay.rowViews[overlay.selected]
        let views = overlay.rowViews
        let origin = scroll.contentView.bounds.origin
        XCTAssertEqual(overlay.selected, 20)
        XCTAssertGreaterThan(origin.y, 0, "twenty rows down has to have scrolled")
        XCTAssertEqual(branches(in: overlay), [:], "no probe has landed before the run loop turns")

        waitForEveryStatus(in: overlay, showing: everyBranch)

        XCTAssertEqual(overlay.selected, 20)
        XCTAssertTrue(overlay.rowViews[overlay.selected] === held, "the selection left its row")
        XCTAssertTrue(held.isSelected)
        XCTAssertEqual(overlay.rowViews.filter(\.isSelected).count, 1)
        XCTAssertTrue(overlay.rowViews.elementsEqual(views, by: ===), "a status refresh replaced or moved a row")
        XCTAssertEqual(scroll.contentView.bounds.origin, origin, "a status refresh moved the list")
    }

    func test_aStatusRefresh_rendersOnlyTheRowsWhoseStatusChanged() throws {
        let overlay = RepoPickerOverlay(
            entries: entries, onChoose: { _, _ in }, onAddWorkspace: {}, onDismiss: {})
        try present(overlay)

        waitForEveryStatus(in: overlay, showing: everyBranch)

        let renders = workspaceRows(in: overlay).map(\.statusRendersForTesting)
        for (index, count) in renders.enumerated() where !Self.repoIndices.contains(index) {
            XCTAssertEqual(count, 1, "Workspace \(index) is no repo, so no probe changes what it shows")
        }
        for index in Self.repoIndices {
            XCTAssertEqual(renders[index], 2, "Workspace \(index) renders once more, when its branch lands")
        }
    }

    func test_aStatusRefresh_keepsADefaultSelectionBelowTheFoldInView() throws {
        let overlay = RepoPickerOverlay(
            entries: entries, hosts: [SSHHostID(alias: "devbox")], hostOpenState: { _ in .here },
            onChoose: { _, _ in }, onAddWorkspace: {}, onDismiss: {})
        try present(overlay)
        let scroll = try scrollView(in: overlay)
        let host = try XCTUnwrap(overlay.rowViews[overlay.selected] as? RepoPickerOverlay.HostRowView)
        let origin = scroll.contentView.bounds.origin
        XCTAssertEqual(overlay.selected, Self.rowCount, "the open host is the default selection")
        XCTAssertGreaterThan(origin.y, 0, "the host row sits below the fold")
        XCTAssertTrue(isInView(host, in: scroll))

        waitForEveryStatus(in: overlay, showing: everyBranch)

        XCTAssertTrue(overlay.rowViews[overlay.selected] === host, "the selection left the host row")
        XCTAssertTrue(host.isSelected)
        XCTAssertTrue(isInView(host, in: scroll))
        XCTAssertEqual(scroll.contentView.bounds.origin, origin, "a status refresh moved the list")
    }

    func test_aStatusRefresh_keepsTheFilterAndItsSelection() throws {
        let overlay = RepoPickerOverlay(
            entries: entries, onChoose: { _, _ in }, onAddWorkspace: {}, onDismiss: {})
        try present(overlay)
        let field = try searchField(in: overlay)
        field.stringValue = "Workspace 1"
        overlay.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        _ = overlay.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:)))
        _ = overlay.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:)))
        let held = overlay.rowViews[overlay.selected]
        let views = overlay.rowViews
        let labels = workspaceRows(in: overlay).map(\.label)
        XCTAssertLessThan(labels.count, Self.rowCount, "the query filtered nothing out")
        XCTAssertTrue(labels.contains("Workspace 14"))
        XCTAssertTrue(held is RepoPickerOverlay.RowView)

        waitForEveryStatus(in: overlay, showing: ["Workspace 14": "main"])

        XCTAssertEqual(workspaceRows(in: overlay).map(\.label), labels, "a status refresh dropped the filter")
        XCTAssertTrue(overlay.rowViews.elementsEqual(views, by: ===), "a status refresh replaced or moved a row")
        XCTAssertTrue(overlay.rowViews[overlay.selected] === held, "the selection left its row")
        XCTAssertTrue(held.isSelected)
    }
}
