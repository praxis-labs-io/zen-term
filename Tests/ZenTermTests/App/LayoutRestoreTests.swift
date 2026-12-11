import AppKit
import LayoutKit
import ServerKit
import TerminalKit
import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class LayoutRestoreTests: WindowTestCase {
    private typealias Doc = LayoutDocument

    private var spawned: [RecordingSurface] = []
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var delegate: AppDelegate?
    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        spawned = []
        TerminalSurfaceFactory.makeOverride = { [weak self] in
            let surface = RecordingSurface()
            self?.spawned.append(surface)
            return surface
        }
        suiteName = "zenterm-layout-restore-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        root = try makeTempDir()
    }

    override func tearDownWithError() throws {
        for c in delegate?.windowsForTesting ?? [] {
            c.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        }
        delegate = nil
        TerminalSurfaceFactory.makeOverride = nil
        defaults.removePersistentDomain(forName: suiteName)
        try super.tearDownWithError()
    }

    private func folder(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.standardizedFileURL
    }

    private func makeDelegate(views: [LayoutViewMemory.Window] = [], copies: [LayoutCopies.Copy] = []) -> AppDelegate {
        let layoutViews = LayoutViewMemory(defaults: defaults)
        layoutViews.remember(views)
        let layoutCopies = LayoutCopies(defaults: defaults)
        for copy in copies { layoutCopies.keep(copy) }
        let d = AppDelegate(
            windowFrames: WindowFrameMemory(defaults: defaults), layoutViews: layoutViews, layoutCopies: layoutCopies)
        delegate = d
        return d
    }

    private func terminal(_ cwd: URL?) -> Doc.Terminal { Doc.Terminal(cwd: cwd?.path, terminal: nil) }

    private func leaf(_ cwd: URL?) -> Doc.Pane { .leaf(terminal(cwd)) }

    private func tab(
        _ panes: Doc.Pane, name: String? = nil, bottom: URL?? = nil, right: URL?? = nil, floats: [Doc.Float] = []
    ) -> Doc.Tab {
        Doc.Tab(
            key: UUID(), name: name, panes: panes,
            drawers: Doc.Drawers(bottom: bottom.map(terminal), right: right.map(terminal)), floats: floats)
    }

    private func workspace(
        _ folder: URL, name: String? = nil, configured: Bool = false, worktree: Doc.Worktree? = nil, tabs: [Doc.Tab]
    ) -> Doc.Workspace {
        Doc.Workspace(
            key: UUID(), folder: folder.path, configured: configured, name: name, pinnedName: nil,
            worktree: worktree, tabs: tabs)
    }

    private func restore(_ data: Data?, in d: AppDelegate, budget: TimeInterval = 10) async {
        d.restoreLayoutForTesting(load: { data }, budget: budget)
        await waitUntil("the launch windows", timeout: .seconds(5)) { !d.windowsForTesting.isEmpty }
    }

    // A pane with no running terminal takes a fresh token, so the comparison leaves tokens out.
    private func captured(_ c: WindowController) -> [Doc.Workspace] {
        c.layout(address: { _ in nil }).map { workspace in
            var workspace = workspace
            workspace.tabs = workspace.tabs.map { $0.mapTerminals { Doc.Terminal(cwd: $0.cwd, terminal: $0.terminal) } }
            return workspace
        }
    }

    func test_aDocumentRestoresTwoWindows_aWorktree_anUnconfiguredWorkspace_aSplitTab_andAnOpenDrawer() async throws {
        let app = try folder("app")
        let sub = try folder("app/sub")
        let checkout = try folder("app-feature")
        let docs = try folder("docs")
        let drawerFolder = try folder("app/drawer")
        let split = tab(
            .split(axis: .vertical, ratio: 0.3, a: leaf(app), b: leaf(sub)), bottom: .some(nil),
            right: .some(drawerFolder))
        let scratch = workspace(app, tabs: [split, tab(leaf(app), name: "Logs")])
        let feature = workspace(
            checkout, name: "Repo: feature", configured: true,
            worktree: Doc.Worktree(parentTitle: "Repo", parentFolder: app.path, name: "feature"),
            tabs: [tab(leaf(checkout))])
        let notes = workspace(
            docs, name: "Notes",
            tabs: [tab(leaf(docs), floats: [Doc.Float(pane: terminal(docs))])]
        )
        let views = [
            LayoutViewMemory.Window(
                frame: nil, sidebarDocked: false, activeWorkspace: scratch.key,
                workspaces: [
                    LayoutViewMemory.Workspace(
                        key: scratch.key, activeTab: scratch.tabs[0].key,
                        tabs: [
                            LayoutViewMemory.Tab(
                                key: scratch.tabs[0].key, focusedPane: nil, bottomDrawerOpen: true,
                                rightDrawerOpen: false),
                            LayoutViewMemory.Tab(
                                key: scratch.tabs[1].key, focusedPane: nil, bottomDrawerOpen: false,
                                rightDrawerOpen: false),
                        ]),
                    LayoutViewMemory.Workspace(
                        key: feature.key, activeTab: feature.tabs[0].key,
                        tabs: [
                            LayoutViewMemory.Tab(
                                key: feature.tabs[0].key, focusedPane: nil, bottomDrawerOpen: false,
                                rightDrawerOpen: false)
                        ]),
                ]),
            LayoutViewMemory.Window(
                frame: nil, sidebarDocked: true, activeWorkspace: notes.key,
                workspaces: [
                    LayoutViewMemory.Workspace(
                        key: notes.key, activeTab: notes.tabs[0].key,
                        tabs: [
                            LayoutViewMemory.Tab(
                                key: notes.tabs[0].key, focusedPane: nil, bottomDrawerOpen: false,
                                rightDrawerOpen: false)
                        ])
                ]),
        ]
        let d = makeDelegate(views: views)

        await restore(try Doc(workspaces: [scratch, feature, notes]).encoded(), in: d)

        let windows = d.windowsForTesting
        XCTAssertEqual(windows.count, 2)
        var drawersReportNoFolder = split
        drawersReportNoFolder.drawers = Doc.Drawers(bottom: Doc.Terminal(cwd: nil), right: Doc.Terminal(cwd: nil))
        let shellsReportNoFolder = Doc.Workspace(
            key: scratch.key, folder: scratch.folder, configured: false, name: nil, pinnedName: nil,
            worktree: nil,
            tabs: [
                drawersReportNoFolder, scratch.tabs[1],
            ])
        XCTAssertEqual(
            windows.map(captured), [[shellsReportNoFolder, feature], [notes]],
            "the restored layout differs from the saved one")
        XCTAssertEqual(windows.map { $0.layoutView(address: { _ in nil }).workspaces }, views.map(\.workspaces))
        XCTAssertEqual(windows.map { $0.layoutView(address: { _ in nil }).sidebarDocked }, [false, true])
        XCTAssertEqual(windows.map { $0.layoutView(address: { _ in nil }).activeWorkspace }, [scratch.key, notes.key])

        let first = try XCTUnwrap(windows.first)
        let shown = try XCTUnwrap(first.controllerForTesting(tab: XCTUnwrap(first.tabOrderForTesting.first)))
        XCTAssertTrue(shown.overlayState.isBottomOpen, "the saved open drawer did not reopen")
        let folders = spawned.prefix(4).compactMap { $0.lastConfig?.workingDirectory?.standardizedFileURL }
        XCTAssertEqual(
            folders.sorted { $0.path < $1.path }, [app, app, drawerFolder, sub],
            "a pane, the right drawer's saved folder, or the bottom drawer's fallback to the focused pane's folder")
        XCTAssertTrue(spawned.allSatisfy { $0.lastConfig?.command == nil }, "a restored pane reran a program")
    }

    func test_aRestoredHelperKeepsItsNameParentAndOutlivesParent_inTheTreeAndAsAFloat() async throws {
        let app = try folder("app")
        func pane(_ address: String, _ token: Int, _ record: PaneRecord? = nil) -> Doc.Terminal {
            Doc.Terminal(cwd: app.path, terminal: address, pane: token, record: record)
        }
        let parent = pane("t1", 40)
        let helper = pane("t2", 41, PaneRecord(name: "tests", parent: 40, labelsPending: true))
        let float = pane("t3", 42, PaneRecord(name: "dev", parent: 40, outlivesParent: true, labelsPending: true))
        let saved = workspace(
            app,
            tabs: [
                tab(
                    .split(axis: .vertical, ratio: 0.5, a: .leaf(parent), b: .leaf(helper)),
                    floats: [
                        Doc.Float(pane: float)
                    ])
            ])
        let live = [("t1", 40), ("t2", 41), ("t3", 42)].map {
            LiveTerminal(address: $0.0, cwd: app.path, labels: [ServerLabel.pane: "\($0.1)"])
        }
        let data = try Doc(workspaces: [saved]).encoded()
        let d = makeDelegate()

        d.restoreLayoutForTesting(load: { data }, live: { live }, budget: 10)
        await waitUntil("the launch windows", timeout: .seconds(5)) { !d.windowsForTesting.isEmpty }

        let c = try XCTUnwrap(d.windowsForTesting.first)
        let records = c.layout(address: { _ in nil }).flatMap(\.tabs).flatMap(\.terminals).map(\.record)
        XCTAssertEqual(
            records,
            [
                nil, Doc.Record(PaneRecord(name: "tests", parent: 40, labelsPending: true)),
                Doc.Record(PaneRecord(name: "dev", parent: 40, outlivesParent: true, labelsPending: true)),
            ])
    }

    func test_aDamagedDocumentOpensOneFreshWindow() async throws {
        let d = makeDelegate()

        await restore(Data("{\"schema\":1,\"workspaces\":[{\"key\":".utf8), in: d)

        XCTAssertEqual(d.windowsForTesting.count, 1)
        let workspaces = try captured(XCTUnwrap(d.windowsForTesting.first))
        XCTAssertEqual(workspaces.count, 1)
        XCTAssertEqual(workspaces.first?.tabs.count, 1)
    }

    func test_anEmptyLayoutOpensOneFreshWindow() async throws {
        let d = makeDelegate()

        await restore(try Doc(workspaces: []).encoded(), in: d)

        XCTAssertEqual(d.windowsForTesting.count, 1)
    }

    private func unstartedServer() -> TerminalServer {
        TerminalServer(executable: root.appendingPathComponent("no-server"), session: "none")
    }

    func test_anUnreachableServerOpensOneFreshWindow_andRecordsNothing() async throws {
        let d = makeDelegate()
        d.terminalServer = unstartedServer()

        var loads = 0

        d.restoreLayoutForTesting(
            load: {
                loads += 1
                throw CocoaError(.fileReadNoPermission)
            }, budget: 10, retryDelays: [0.05])
        await waitUntil("three failed loads", timeout: .seconds(5)) { loads >= 3 }

        XCTAssertEqual(d.windowsForTesting.count, 1)
        XCTAssertFalse(d.isRecordingLayoutForTesting, "a layout it never read could be overwritten")
    }

    func test_aServerThatAnswersAfterAFailedLoad_replacesTheUntouchedFreshWindow_thenRecords() async throws {
        let docs = try folder("docs")
        let notes = workspace(docs, name: "Notes", tabs: [tab(leaf(docs))])
        let data = try Doc(workspaces: [notes]).encoded()
        let d = makeDelegate()
        d.terminalServer = unstartedServer()
        let (answered, answer) = AsyncStream<Void>.makeStream()
        var attempts = 0
        var revealed = 0

        d.restoreLayoutForTesting(
            load: {
                attempts += 1
                if attempts == 1 { throw CocoaError(.fileReadNoPermission) }
                for await _ in answered { break }
                return data
            }, budget: 10, retryDelays: [0.05], then: { revealed += 1 })
        await waitUntil("the fresh window", timeout: .seconds(5)) { d.windowsForTesting.count == 1 }
        let fresh = try XCTUnwrap(d.windowsForTesting.first)
        XCTAssertEqual(revealed, 1, "a menu bar choice skipped the fresh window a failed load opened")
        answer.yield()

        await waitUntil("the restored window alone", timeout: .seconds(5)) {
            d.windowsForTesting.count == 1 && d.windowsForTesting.first !== fresh
        }
        XCTAssertEqual(d.windowsForTesting.map(captured), [[notes]])
        await waitUntil("the recorder", timeout: .seconds(5)) { d.isRecordingLayoutForTesting }
        XCTAssertEqual(revealed, 1, "the restore that answered later ran the menu bar choice again")
    }

    func test_aMachineANewerAppWroteFor_keepsItsUpdateRow_whileTheServerHasListedNoMachines() async throws {
        let newer = LayoutCopies.Copy(
            machineID: "id-air", machine: "air", version: 4, json: Data(#"{"schema": 99, "workspaces": []}"#.utf8))
        let d = makeDelegate(copies: [newer])
        d.terminalServer = unstartedServer()

        await restore(try Doc(workspaces: []).encoded(), in: d)
        await waitUntil("the recorder", timeout: .seconds(5)) { d.isRecordingLayoutForTesting }

        let sections = try XCTUnwrap(d.windowsForTesting.first).sidebarForTesting.view.sectionsForTesting
        XCTAssertEqual(sections.map(\.machine), [nil, "id-air"])
        XCTAssertEqual(sections.last?.noticeForTesting, "Update ZenTerm to show air's workspaces")
    }

    func test_aConfiguredTabRerunsItsOwnMainCommandInItsOwnPane() async throws {
        let app = try folder("app")
        let config = Workspace(
            title: "App", path: app, tabs: [Workspace.Tab(main: "nvim"), Workspace.Tab(main: "lazygit")], env: [:])
        let lazygit = Doc.Tab(
            key: UUID(), name: nil, panes: .split(axis: .vertical, ratio: 0.5, a: leaf(app), b: leaf(app)),
            drawers: Doc.Drawers(bottom: nil, right: nil), floats: [], recipe: Doc.Recipe(tab: 1, mainPane: 1))
        let added = tab(leaf(app))
        let layout = workspace(app, name: "App", configured: true, tabs: [lazygit, added])
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), initialCWD: nil)
        defer { c.windowWillClose(Notification(name: NSWindow.willCloseNotification)) }
        spawned = []

        c.restore(
            [
                LayoutRestore.RestoredWorkspace(
                    layout: layout, machineID: nil, config: config, origin: nil, view: nil, focusedPanes: [:])
            ], active: 0)
        c.mountAndStart()

        let commands = spawned.map { surface in
            ([surface.lastConfig?.command] + (surface.lastConfig?.args ?? [])).compactMap { $0 }.joined(separator: " ")
        }
        XCTAssertEqual(commands.count, 3)
        XCTAssertFalse(commands[0].contains("lazygit"), "the main command ran in the wrong pane")
        XCTAssertTrue(commands[1].contains("lazygit"), "the tab's own main command did not rerun in its pane")
        XCTAssertFalse(commands.joined().contains("nvim"), "a closed configured tab's command reran")
        XCTAssertEqual(captured(c).first?.tabs.map(\.recipe), [Doc.Recipe(tab: 1, mainPane: 1), nil])
    }

    private func lateLayout(
        after touch: (WindowController) throws -> Void = { _ in }
    ) async throws -> (delegate: AppDelegate, fresh: WindowController, restored: Doc.Workspace) {
        let docs = try folder("docs")
        let notes = workspace(docs, name: "Notes", tabs: [tab(leaf(docs))])
        let data = try Doc(workspaces: [notes]).encoded()
        let d = makeDelegate()
        let (answered, answer) = AsyncStream<Void>.makeStream()

        d.restoreLayoutForTesting(
            load: {
                for await _ in answered { break }
                return data
            }, live: { [] }, budget: 0.05)
        await waitUntil("the fresh window", timeout: .seconds(5)) { d.windowsForTesting.count == 1 }
        let fresh = try XCTUnwrap(d.windowsForTesting.first)
        XCTAssertNotEqual(captured(fresh), [notes], "the fresh window waited for the layout")
        try touch(fresh)
        answer.yield()

        await waitUntil("the late layout's window", timeout: .seconds(5)) {
            d.windowsForTesting.contains { self.captured($0) == [notes] }
        }
        return (d, fresh, notes)
    }

    private func assertAUsedFreshWindowStays(
        file: StaticString = #filePath, line: UInt = #line, _ touch: (WindowController) throws -> Void
    ) async throws {
        let (d, fresh, notes) = try await lateLayout(after: touch)

        XCTAssertEqual(d.windowsForTesting.count, 2, "the late layout closed a used window", file: file, line: line)
        XCTAssertTrue(d.windowsForTesting.first === fresh, file: file, line: line)
        XCTAssertEqual(d.windowsForTesting.last.map(captured), [notes], file: file, line: line)
    }

    func test_aLateLayout_closesTheFreshWindowNothingHappenedIn() async throws {
        let (d, fresh, notes) = try await lateLayout()

        XCTAssertEqual(d.windowsForTesting.map(captured), [[notes]])
        XCTAssertFalse(fresh.window.isVisible, "the untouched fresh window stayed on screen")
    }

    private func seedALaunchDiagnosticAndAConflict() throws {
        ConfigLoader.defaultRootOverrideForTesting = root
        addTeardownBlock { await MainActor.run { ConfigReset.toBuiltIn() } }
        try "font-size = 200\nkeybind = split_vertical=cmd+shift+p\n"
            .write(to: root.appendingPathComponent("config"), atomically: true, encoding: .utf8)
        AppConfig.reload()
    }

    private func notices(in c: WindowController?) -> Int {
        func toasts(in view: NSView) -> Int { view.subviews.reduce(view is ToastView ? 1 : 0) { $0 + toasts(in: $1) } }
        return c?.window.contentView.map(toasts) ?? 0
    }

    func test_aLayoutLoadedInTime_showsTheLaunchConfigNoticesInItsFirstWindow() async throws {
        try seedALaunchDiagnosticAndAConflict()
        let docs = try folder("docs")
        let d = makeDelegate()

        await restore(try Doc(workspaces: [workspace(docs, tabs: [tab(leaf(docs))])]).encoded(), in: d)

        await waitUntil("the launch notices", timeout: .seconds(5)) { self.notices(in: d.windowsForTesting.first) == 2 }
    }

    func test_aLoadThatFails_showsTheLaunchConfigNoticesInTheFreshWindow() async throws {
        try seedALaunchDiagnosticAndAConflict()
        let d = makeDelegate()

        d.restoreLayoutForTesting(load: { throw CocoaError(.fileReadNoPermission) }, budget: 10)

        await waitUntil("the launch notices", timeout: .seconds(5)) { self.notices(in: d.windowsForTesting.first) == 2 }
    }

    func test_aLateLayout_showsTheLaunchConfigNoticesInTheFreshWindow_thenInTheOneThatReplacesIt() async throws {
        try seedALaunchDiagnosticAndAConflict()
        var shownInFresh = 0

        let (d, fresh, _) = try await lateLayout { shownInFresh = self.notices(in: $0) }

        XCTAssertEqual(shownInFresh, 2, "the fresh window opened without the launch notices")
        XCTAssertFalse(fresh.window.isVisible, "reading the notices kept the fresh window open")
        XCTAssertEqual(d.windowsForTesting.count, 1)
        await waitUntil("the launch notices", timeout: .seconds(5)) { self.notices(in: d.windowsForTesting.first) == 2 }
    }

    func test_aLateLayout_keepsAFreshWindowAKeyWasTypedIn() async throws {
        try await assertAUsedFreshWindowStays { try sendKeys(typing: "l", to: $0) }
    }

    func test_aLateLayout_keepsAFreshWindowThatWasClicked() async throws {
        try await assertAUsedFreshWindowStays { fresh in
            let press = try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: .leftMouseDown, location: NSPoint(x: 40, y: 40), modifierFlags: [], timestamp: 0,
                    windowNumber: fresh.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            fresh.window.sendEvent(press)
        }
    }

    func test_aLateLayout_keepsAFreshWindowAMenuShortcutWasPressedIn() async throws {
        try await assertAUsedFreshWindowStays { fresh in
            let paste = try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                    windowNumber: fresh.window.windowNumber, context: nil, characters: "v",
                    charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9))
            fresh.window.makeKey()
            NSApp.sendEvent(paste)
        }
    }

    func test_aLateLayout_keepsAFreshWindowWithACardOpenedFromTheMenuBar() async throws {
        try await assertAUsedFreshWindowStays { $0.openReportIssue() }
    }

    func test_aLateLayout_keepsAFreshWindowAnAppWideShortcutWasPressedIn() async throws {
        try await assertAUsedFreshWindowStays { _ in self.delegate?.routeForTesting(.checkForUpdates) }
    }

    func test_aLateLayout_keepsAFreshWindowAShortcutActedOn() async throws {
        try await assertAUsedFreshWindowStays { $0.handle(.toggleSidebar) }
    }

    func test_aLateLayout_keepsAFreshWindowWhosePaneTookInput() async throws {
        try await assertAUsedFreshWindowStays { _ in self.spawned.first?.hasTakenInput = true }
    }

    func test_aLateLayout_keepsAFreshWindowWithASecondPane() async throws {
        try await assertAUsedFreshWindowStays { fresh in
            let tab = try XCTUnwrap(fresh.tabOrderForTesting.first)
            try XCTUnwrap(fresh.controllerForTesting(tab: tab)).split(.vertical)
        }
    }

    func test_aLateLayout_keepsAFreshWindowThatWasMoved() async throws {
        try await assertAUsedFreshWindowStays { fresh in
            let origin = fresh.window.frame.origin
            fresh.window.setFrameOrigin(NSPoint(x: origin.x + 24, y: origin.y - 24))
        }
    }
}
