import AppKit
import XCTest

@testable import ZenTerm

final class OverlayReapplyThemeTests: WindowTestCase {
    private var originalTheme: AppTheme!
    private var tempRoots: [URL] = []

    override func setUp() {
        super.setUp()
        originalTheme = Theme.current
    }

    override func tearDownWithError() throws {
        Theme.setCurrentForTesting(originalTheme)
        for dir in tempRoots { try? FileManager.default.removeItem(at: dir) }
        tempRoots = []
        try super.tearDownWithError()
    }

    private func makeAlternateTheme() throws -> AppTheme {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-overlay-reapply-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempRoots.append(dir)
        try """
        background = #010101
        foreground = #fefefe
        palette = 1=#ff0000
        palette = 5=#00ff00
        # The accent slot, named from the constant rather than pinned. Last, so it still wins if
        # `themeDefault` ever returns to slot 5.
        palette = \(AccentSlot.themeDefault.ansiIndex)=#00ffff
        """.write(to: dir.appendingPathComponent("theme"), atomically: true, encoding: .utf8)
        return ConfigLoader.loadAppTheme(configRoot: dir, general: .builtIn)
    }

    private func makeWindow() -> NSWindow {
        NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 700),
            styleMask: [.borderless], backing: .buffered, defer: false)
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    func test_reapplyTheme_keepsTheRepoPickerSearchQuery() throws {
        let overlay = RepoPickerOverlay(
            entries: [],
            onChoose: { _, _ in }, onAddWorkspace: {}, onDismiss: {})
        overlay.translatesAutoresizingMaskIntoConstraints = true
        let window = makeWindow()
        window.contentView?.addSubview(overlay)
        overlay.frame = NSRect(x: 0, y: 0, width: 560, height: 400)

        guard
            let searchField = descendants(of: overlay).compactMap({ $0 as? NSTextField })
                .first(where: { $0.isEditable })
        else {
            return XCTFail("expected the search field")
        }
        searchField.stringValue = "swap"

        Theme.setCurrentForTesting(try makeAlternateTheme())
        overlay.reapplyThemeTree()

        XCTAssertEqual(searchField.stringValue, "swap")
    }

    func test_reapplyTheme_keepsTheWorkspaceFormsTypedTitle() throws {
        let overlay = WorkspaceFormOverlay(
            existingTitles: [],
            onSubmit: { _ in nil }, onCancel: {}, onDismiss: {})
        overlay.translatesAutoresizingMaskIntoConstraints = true
        let window = makeWindow()
        window.contentView?.addSubview(overlay)
        overlay.frame = NSRect(x: 0, y: 0, width: 460, height: 640)

        guard
            let titleField = descendants(of: overlay).compactMap({ $0 as? FieldBox })
                .first(where: { $0.placeholder == "Named after the folder" })
        else {
            return XCTFail("expected the title field")
        }
        titleField.setText("my-project")

        Theme.setCurrentForTesting(try makeAlternateTheme())
        overlay.reapplyThemeTree()

        XCTAssertEqual(titleField.text, "my-project")
    }

    func test_reapplyTheme_keepsTheNewWorktreesTypedBranch() throws {
        let overlay = makeWorktreeCard()
        let window = makeWindow()
        window.contentView?.addSubview(overlay)
        overlay.frame = NSRect(x: 0, y: 0, width: 460, height: 480)

        guard
            let branchField = descendants(of: overlay).compactMap({ $0 as? FieldBox })
                .first(where: { $0.placeholder == "feature/name" })
        else {
            return XCTFail("expected the branch field")
        }
        branchField.setText("feature/zen-473")

        Theme.setCurrentForTesting(try makeAlternateTheme())
        overlay.reapplyThemeTree()

        XCTAssertEqual(branchField.text, "feature/zen-473", "the typed branch survives the recolor")
    }

    func test_reapplyTheme_keepsTheOpenBranchListAndTheQuery() throws {
        let field = SuggestionField(placeholder: "feature/name", leading: .symbol("arrow.branch"))
        let window = makeWindow()
        window.contentView?.addSubview(field)
        field.frame = NSRect(x: 20, y: 200, width: 400, height: ChromeMetrics.Height.control)
        field.setSuggestions(["feature/zen-454"])
        field.box.setText("zen")
        field.box.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field.box.field))
        XCTAssertTrue(field.isListOpen)

        Theme.setCurrentForTesting(try makeAlternateTheme())
        field.reapplyThemeTree()

        XCTAssertTrue(
            descendants(of: try XCTUnwrap(window.contentView)).contains {
                ($0 as? NSTextField)?.stringValue == "feature/zen-454"
            }, "the list came down instead of recoloring")
        XCTAssertEqual(field.text, "zen", "the query survives the recolor")
        field.closeList()
    }

    private func makeWorktreeCard() -> NewWorktreeOverlay {
        let workspace = Workspace(
            title: "ZenTerm", path: FileManager.default.temporaryDirectory,
            tabs: [], env: [:], carry: ["node_modules"])
        let overlay = NewWorktreeOverlay(
            workspace: workspace,
            options: WorktreeStore.CreateOptions(
                branches: [], defaultBase: "origin/main", currentBranch: "main", holders: [:]),
            onSubmit: { _ in }, onCancel: {}, onDismiss: {})
        overlay.translatesAutoresizingMaskIntoConstraints = true
        return overlay
    }

    func test_reapplyTheme_keepsWhatTheCarryListPicked() throws {
        let overlay = WorkspaceFormOverlay(
            existingTitles: [],
            onSubmit: { _ in nil }, onCancel: {}, onDismiss: {})
        overlay.translatesAutoresizingMaskIntoConstraints = true
        let window = makeWindow()
        window.contentView?.addSubview(overlay)
        overlay.frame = NSRect(x: 0, y: 0, width: 460, height: 640)

        let carry = try XCTUnwrap(descendants(of: overlay).compactMap { $0 as? CarryPicker }.first)
        carry.settle = 0
        carry.probe = { _, _ in
            IgnoredCatalog(entries: ["node_modules"], resting: ["node_modules"], fileCounts: [:], directories: [])
        }
        carry.setCarried(["node_modules"])
        let landed = expectation(description: "catalog")
        carry.onChanged = { if carry.dropdownForTesting != nil { landed.fulfill() } }
        carry.workspaceFolder = FileManager.default.temporaryDirectory
        wait(for: [landed], timeout: 2)
        carry.onChanged = nil
        let list = try XCTUnwrap(carry.dropdownForTesting)

        Theme.setCurrentForTesting(try makeAlternateTheme())
        overlay.reapplyThemeTree()

        XCTAssertEqual(carry.carried, ["node_modules"], "a recolor never loses what was picked")
        XCTAssertEqual(list.buttonTitleForTesting, "1 chosen")
    }

    func test_reapplyTheme_keepsTheEnvRowsTypedKey() throws {
        let overlay = WorkspaceFormOverlay(
            existingTitles: [],
            onSubmit: { _ in nil }, onCancel: {}, onDismiss: {})
        overlay.translatesAutoresizingMaskIntoConstraints = true
        let window = makeWindow()
        window.contentView?.addSubview(overlay)
        overlay.frame = NSRect(x: 0, y: 0, width: 460, height: 640)

        guard
            let addVarButton = descendants(of: overlay).compactMap({ $0 as? AppButton })
                .first(where: { $0.attributedTitle.string == "＋ Add Variable" })
        else {
            return XCTFail("expected the add-variable button")
        }
        addVarButton.onTap()

        guard
            let keyBox = descendants(of: overlay).compactMap({ $0 as? FieldBox })
                .first(where: { $0.placeholder == "KEY" })
        else {
            return XCTFail("expected the env row's KEY field")
        }
        keyBox.setText("FOO")

        Theme.setCurrentForTesting(try makeAlternateTheme())
        overlay.reapplyThemeTree()

        XCTAssertEqual(keyBox.text, "FOO")
    }
}
