import AppKit
import TerminalKit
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

    private func makeDelegate(views: [LayoutViewMemory.Window] = []) -> AppDelegate {
        let layoutViews = LayoutViewMemory(defaults: defaults)
        layoutViews.remember(views)
        let d = AppDelegate(windowFrames: WindowFrameMemory(defaults: defaults), layoutViews: layoutViews)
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
            key: UUID(), folder: folder.path, host: nil, configured: configured, name: name, pinnedName: nil,
            worktree: worktree, tabs: tabs)
    }

    private func restore(_ data: Data?, in d: AppDelegate, budget: TimeInterval = 10) async {
        d.restoreLayoutForTesting(load: { data }, budget: budget)
        await eventually("the launch windows") { !d.windowsForTesting.isEmpty }
    }

    private func eventually(
        _ what: String, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line,
        _ condition: () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return XCTFail("timed out waiting for \(what)", file: file, line: line) }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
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
                        key: scratch.key, activeTab: 0,
                        tabs: [
                            LayoutViewMemory.Tab(focusedPane: 1, bottomDrawerOpen: true, rightDrawerOpen: false),
                            LayoutViewMemory.Tab(focusedPane: 0, bottomDrawerOpen: false, rightDrawerOpen: false),
                        ]),
                    LayoutViewMemory.Workspace(
                        key: feature.key, activeTab: 0,
                        tabs: [LayoutViewMemory.Tab(focusedPane: 0, bottomDrawerOpen: false, rightDrawerOpen: false)]),
                ]),
            LayoutViewMemory.Window(
                frame: nil, sidebarDocked: true, activeWorkspace: notes.key,
                workspaces: [
                    LayoutViewMemory.Workspace(
                        key: notes.key, activeTab: 0,
                        tabs: [LayoutViewMemory.Tab(focusedPane: 0, bottomDrawerOpen: false, rightDrawerOpen: false)])
                ]),
        ]
        let d = makeDelegate(views: views)

        await restore(try Doc(workspaces: [scratch, feature, notes]).encoded(), in: d)

        let windows = d.windowsForTesting
        XCTAssertEqual(windows.count, 2)
        var drawersReportNoFolder = split
        drawersReportNoFolder.drawers = Doc.Drawers(bottom: Doc.Terminal(cwd: nil), right: Doc.Terminal(cwd: nil))
        let shellsReportNoFolder = Doc.Workspace(
            key: scratch.key, folder: scratch.folder, host: nil, configured: false, name: nil, pinnedName: nil,
            worktree: nil,
            tabs: [
                drawersReportNoFolder, scratch.tabs[1],
            ])
        XCTAssertEqual(
            windows.map(captured), [[shellsReportNoFolder, feature], [notes]],
            "the restored layout differs from the saved one")
        XCTAssertEqual(windows.map { $0.layoutView().workspaces }, views.map(\.workspaces))
        XCTAssertEqual(windows.map { $0.layoutView().sidebarDocked }, [false, true])
        XCTAssertEqual(windows.map { $0.layoutView().activeWorkspace }, [scratch.key, notes.key])

        let first = try XCTUnwrap(windows.first)
        let shown = try XCTUnwrap(first.controllerForTesting(tab: XCTUnwrap(first.tabOrderForTesting.first)))
        XCTAssertTrue(shown.overlayState.isBottomOpen, "the saved open drawer did not reopen")
        let folders = spawned.prefix(4).compactMap { $0.lastConfig?.workingDirectory?.standardizedFileURL }
        XCTAssertEqual(
            folders.sorted { $0.path < $1.path }, [app, drawerFolder, sub, sub],
            "a pane, the right drawer's saved folder, or the bottom drawer's fallback to the focused pane's folder")
        XCTAssertTrue(spawned.allSatisfy { $0.lastConfig?.command == nil }, "a restored pane reran a program")
    }

    func test_aRestoredHelperKeepsItsNameParentAndOutlivesParent_inTheTreeAndAsAFloat() async throws {
        let app = try folder("app")
        func pane(_ address: String, _ token: Int, _ record: PaneRecord? = nil) -> Doc.Terminal {
            Doc.Terminal(cwd: app.path, terminal: address, pane: token, record: record)
        }
        let parent = pane("t1", 40)
        let helper = pane("t2", 41, PaneRecord(name: "tests", parent: 40))
        let float = pane("t3", 42, PaneRecord(name: "dev", parent: 40, outlivesParent: true))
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
        await eventually("the launch windows") { !d.windowsForTesting.isEmpty }

        let c = try XCTUnwrap(d.windowsForTesting.first)
        let records = c.layout(address: { _ in nil }).flatMap(\.tabs).flatMap(\.terminals).map(\.record)
        XCTAssertEqual(
            records,
            [
                nil, Doc.Record(PaneRecord(name: "tests", parent: 40)),
                Doc.Record(PaneRecord(name: "dev", parent: 40, outlivesParent: true)),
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

        d.restoreLayoutForTesting(
            load: { throw CocoaError(.fileReadNoPermission) }, budget: 10, retryDelays: [0.05])
        await eventually("the fresh window") { !d.windowsForTesting.isEmpty }
        try await Task.sleep(nanoseconds: 300_000_000)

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
        await eventually("the fresh window") { d.windowsForTesting.count == 1 }
        let fresh = try XCTUnwrap(d.windowsForTesting.first)
        XCTAssertEqual(revealed, 1, "a menu bar choice skipped the fresh window a failed load opened")
        answer.yield()

        await eventually("the restored window alone") {
            d.windowsForTesting.count == 1 && d.windowsForTesting.first !== fresh
        }
        XCTAssertEqual(d.windowsForTesting.map(captured), [[notes]])
        await eventually("the recorder") { d.isRecordingLayoutForTesting }
        XCTAssertEqual(revealed, 1, "the restore that answered later ran the menu bar choice again")
    }

    func test_aConfiguredTabRerunsItsOwnMainCommandInItsOwnPane() async throws {
        let app = try folder("app")
        let config = Workspace(
            title: "App", path: app, tabs: [Workspace.Tab(main: "nvim"), Workspace.Tab(main: "lazygit")], env: [:])
        let lazygit = Doc.Tab(
            name: nil, panes: .split(axis: .vertical, ratio: 0.5, a: leaf(app), b: leaf(app)),
            drawers: Doc.Drawers(bottom: nil, right: nil), floats: [], recipe: Doc.Recipe(tab: 1, mainPane: 1))
        let added = tab(leaf(app))
        let layout = workspace(app, name: "App", configured: true, tabs: [lazygit, added])
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), initialCWD: nil)
        defer { c.windowWillClose(Notification(name: NSWindow.willCloseNotification)) }
        spawned = []

        c.restore([LayoutRestore.RestoredWorkspace(layout: layout, config: config, origin: nil, view: nil)], active: 0)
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
        await eventually("the fresh window") { d.windowsForTesting.count == 1 }
        let fresh = try XCTUnwrap(d.windowsForTesting.first)
        XCTAssertNotEqual(captured(fresh), [notes], "the fresh window waited for the layout")
        try touch(fresh)
        answer.yield()

        await eventually("the late layout's window") { d.windowsForTesting.contains { self.captured($0) == [notes] } }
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

        await eventually("the launch notices") { self.notices(in: d.windowsForTesting.first) == 2 }
    }

    func test_aLoadThatFails_showsTheLaunchConfigNoticesInTheFreshWindow() async throws {
        try seedALaunchDiagnosticAndAConflict()
        let d = makeDelegate()

        d.restoreLayoutForTesting(load: { throw CocoaError(.fileReadNoPermission) }, budget: 10)

        await eventually("the launch notices") { self.notices(in: d.windowsForTesting.first) == 2 }
    }

    func test_aLateLayout_showsTheLaunchConfigNoticesInTheFreshWindow_thenInTheOneThatReplacesIt() async throws {
        try seedALaunchDiagnosticAndAConflict()
        var shownInFresh = 0

        let (d, fresh, _) = try await lateLayout { shownInFresh = self.notices(in: $0) }

        XCTAssertEqual(shownInFresh, 2, "the fresh window opened without the launch notices")
        XCTAssertFalse(fresh.window.isVisible, "reading the notices kept the fresh window open")
        XCTAssertEqual(d.windowsForTesting.count, 1)
        await eventually("the launch notices") { self.notices(in: d.windowsForTesting.first) == 2 }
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

    func test_workspacesTheViewStateMissesJoinTheLastWindow_andHostsAreSkipped() throws {
        let a = workspace(try folder("a"), tabs: [tab(leaf(nil))])
        let b = workspace(try folder("b"), tabs: [tab(leaf(nil))])
        let host = Doc.Workspace(
            key: UUID(), folder: "/", host: "box", configured: false, name: nil, pinnedName: nil, worktree: nil,
            tabs: [tab(leaf(nil))])
        let views = [
            LayoutViewMemory.Window(
                frame: nil, sidebarDocked: true, activeWorkspace: nil,
                workspaces: [LayoutViewMemory.Workspace(key: UUID(), activeTab: 0, tabs: [])]),
            LayoutViewMemory.Window(
                frame: nil, sidebarDocked: false, activeWorkspace: a.key,
                workspaces: [LayoutViewMemory.Workspace(key: a.key, activeTab: 0, tabs: [])]),
        ]

        let restore = LayoutRestore(document: Doc(workspaces: [host, a, b]), live: [], views: views, configs: [])

        XCTAssertEqual(restore.windows.count, 1)
        XCTAssertEqual(restore.windows.first?.workspaces.map(\.layout), [a, b])
        XCTAssertEqual(restore.windows.first?.sidebarDocked, false)
    }

    func test_aRunningTerminalKeepsItsAddressAndTakesItsLabeledToken_andAGoneOneKeepsOnlyItsAddress() throws {
        let app = try folder("app")
        var running = terminal(app)
        running.terminal = "t1"
        running.record = Doc.Record(PaneRecord(name: "tests", parent: 3))
        var gone = terminal(app)
        gone.terminal = "t2"
        gone.pane = 5
        gone.record = Doc.Record(PaneRecord(name: "dev", parent: 3))
        let saved = workspace(app, tabs: [tab(.split(axis: .vertical, ratio: 0.5, a: .leaf(running), b: .leaf(gone)))])
        let live = [LiveTerminal(address: "t1", cwd: app.path, labels: [ServerLabel.pane: "77"])]

        let restore = LayoutRestore(document: Doc(workspaces: [saved]), live: live, views: [], configs: [])

        let restored = try XCTUnwrap(restore.windows.first?.workspaces.first?.layout.tabs.first?.panes.terminals)
        XCTAssertEqual(
            restored.map(\.terminal), ["t1", "t2"], "a gone pane lost the address its relaunch outcome names")
        XCTAssertEqual(restored.map(\.pane), [77, nil], "a running pane takes its terminal's token, a gone one none")
        XCTAssertEqual(restored.map(\.record?.name), ["tests", nil], "a fresh shell kept a gone helper's record")
        XCTAssertEqual(restore.orphans, [])
    }

    func test_aRunningTerminalNoPaneNames_isAnOrphan_withOrWithoutAPaneLabel_andAScratchWithNoTabIsStray() throws {
        let app = try folder("app")
        let saved = workspace(app, tabs: [tab(leaf(app))])
        let tabKey = UUID()
        let live = [
            LiveTerminal(
                address: "t9", cwd: app.path,
                labels: [
                    ServerLabel.workspace: saved.key.uuidString, ServerLabel.tab: tabKey.uuidString,
                    ServerLabel.pane: "12",
                ]),
            LiveTerminal(address: "t10", cwd: "/", labels: [ServerLabel.pane: "13"]),
            LiveTerminal(address: "t11", cwd: "/", labels: [ServerLabel.tool: ServerLabel.scratchTool]),
            LiveTerminal(address: "t12", cwd: "/", labels: ["zen.window": "1"]),
        ]

        let restore = LayoutRestore(document: Doc(workspaces: [saved]), live: live, views: [], configs: [])

        XCTAssertEqual(
            restore.orphans,
            [
                LayoutRestore.Orphan(
                    terminal: Doc.Terminal(cwd: app.path, terminal: "t9", pane: 12), workspace: saved.key, tab: tabKey),
                LayoutRestore.Orphan(
                    terminal: Doc.Terminal(cwd: "/", terminal: "t10", pane: 13), workspace: nil, tab: nil),
                LayoutRestore.Orphan(
                    terminal: Doc.Terminal(cwd: "/", terminal: "t12", pane: nil), workspace: nil, tab: nil),
            ])
        XCTAssertEqual(restore.scratchByTab, [:])
        XCTAssertEqual(restore.strayScratch, ["t11"])
    }

    func test_anUnlabeledTerminalTakesTheDeepestConfiguredWorkspaceHoldingItsFolder_throughASymlink() throws {
        let outer = try folder("outer")
        let inner = try folder("outer/inner")
        let source = try folder("outer/inner/src")
        let elsewhere = try folder("elsewhere")
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: inner)
        let (outerKey, linkedKey) = (UUID(), UUID())
        let live = [
            LiveTerminal(address: "t1", cwd: source.resolvingSymlinksInPath().path, labels: [:]),
            LiveTerminal(address: "t2", cwd: outer.path, labels: [:]),
            LiveTerminal(address: "t3", cwd: elsewhere.path, labels: [:]),
            LiveTerminal(address: "t4", cwd: source.path, labels: [ServerLabel.pane: "9"]),
        ]

        let orphans = LayoutRestore.orphans(among: live, configuredFolders: [outerKey: outer, linkedKey: link])

        XCTAssertEqual(orphans.map(\.terminal.terminal), ["t1", "t2", "t3", "t4"])
        XCTAssertEqual(
            orphans.map(\.workspace), [linkedKey, outerKey, nil, nil],
            "the deepest folder, the only folder, no folder, and a pane's terminal keeps the existing rules")
    }

    func test_aScratchTerminalIsKeptForItsTab_andASecondOneForThatTabIsStray() throws {
        let app = try folder("app")
        let saved = workspace(app, tabs: [tab(leaf(app))])
        let tabKey = UUID()
        let otherKey = UUID()
        func scratch(_ address: String, tab: UUID) -> LiveTerminal {
            LiveTerminal(
                address: address, cwd: app.path,
                labels: [
                    ServerLabel.workspace: saved.key.uuidString, ServerLabel.tab: tab.uuidString,
                    ServerLabel.tool: ServerLabel.scratchTool,
                ])
        }
        let live = [scratch("s1", tab: tabKey), scratch("s2", tab: otherKey), scratch("s3", tab: tabKey)]

        let restore = LayoutRestore(document: Doc(workspaces: [saved]), live: live, views: [], configs: [])

        XCTAssertEqual(restore.scratchByTab, [tabKey: "s1", otherKey: "s2"])
        XCTAssertEqual(restore.strayScratch, ["s3"])
        XCTAssertEqual(restore.orphans, [], "a Scratch terminal is never an orphan")
    }

    private func at(_ address: String) -> Doc.Terminal { Doc.Terminal(cwd: "/", terminal: address) }

    private func running(_ addresses: String...) -> [LiveTerminal] {
        addresses.map { LiveTerminal(address: $0, cwd: "/", labels: [:]) }
    }

    func test_aPaneWhoseProgramEndedForGoodCloses_aTabClosesWithItsLastPane_andTheViewFollows() throws {
        let app = try folder("app")
        var split = tab(
            .split(
                axis: .vertical, ratio: 0.5, a: .leaf(at("t1")),
                b: .split(axis: .horizontal, ratio: 0.3, a: .leaf(at("t2")), b: .leaf(at("t3")))),
            floats: [Doc.Float(pane: at("t5")), Doc.Float(pane: at("t6"))])
        split.drawers = Doc.Drawers(bottom: at("t4"), right: nil)
        var emptied = tab(.leaf(at("t7")))
        emptied.drawers = Doc.Drawers(bottom: nil, right: at("t8"))
        let last = tab(.leaf(at("t9")))
        let saved = workspace(app, tabs: [split, emptied, last])
        func view(_ focused: Int) -> LayoutViewMemory.Tab {
            LayoutViewMemory.Tab(focusedPane: focused, bottomDrawerOpen: true, rightDrawerOpen: false)
        }
        let views = [
            LayoutViewMemory.Window(
                frame: nil, sidebarDocked: true, activeWorkspace: saved.key,
                workspaces: [
                    LayoutViewMemory.Workspace(key: saved.key, activeTab: 2, tabs: [view(2), view(0), view(0)])
                ])
        ]

        let restore = LayoutRestore(
            document: Doc(workspaces: [saved]), live: running("t1", "t6", "t8", "t9"),
            endedForGood: ["t2", "t4", "t5", "t7"], views: views, configs: [])

        let restored = try XCTUnwrap(restore.windows.first?.workspaces.first)
        XCTAssertEqual(restored.layout.tabs.map(\.key), [split.key, last.key], "a tab outlived its last pane")
        let panes = try XCTUnwrap(restored.layout.tabs.first?.panes)
        guard case .split(.vertical, 0.5, .leaf(let a), .leaf(let b)) = panes else {
            return XCTFail("the split did not collapse onto the pane left: \(panes)")
        }
        XCTAssertEqual([a.terminal, b.terminal], ["t1", "t3"], "a lost terminal's pane closed with the exited one")
        XCTAssertNil(restored.layout.tabs.first?.drawers.bottom)
        XCTAssertEqual(restored.layout.tabs.first?.floats.map(\.pane.terminal), ["t6"])
        XCTAssertEqual(restored.view?.activeTab, 1)
        XCTAssertEqual(restored.view?.tabs.map(\.focusedPane), [1, 0])
        XCTAssertEqual(restore.closedWithTab, ["t8"])
        XCTAssertEqual(restore.orphans, [])
    }

    func test_aRecipesMainPaneWhoseProgramEndedForGoodStays_withNoTerminal_soItsCommandReruns() throws {
        let app = try folder("app")
        var recipe = tab(.split(axis: .vertical, ratio: 0.5, a: .leaf(at("t1")), b: .leaf(at("t2"))))
        recipe.recipe = Doc.Recipe(tab: 0, mainPane: 1)
        let saved = workspace(app, tabs: [recipe])

        let restore = LayoutRestore(
            document: Doc(workspaces: [saved]), live: [], endedForGood: ["t1", "t2"], views: [], configs: [])

        let tab = try XCTUnwrap(restore.windows.first?.workspaces.first?.layout.tabs.first)
        XCTAssertEqual(tab.panes, .leaf(Doc.Terminal(cwd: "/", terminal: nil)))
        XCTAssertEqual(tab.recipe, Doc.Recipe(tab: 0, mainPane: 0))
    }

    func test_aLayoutWhoseEveryPaneEndedForGoodRestoresNoWindow() throws {
        let saved = workspace(try folder("app"), tabs: [tab(.leaf(at("t1"))), tab(.leaf(at("t2")))])

        let restore = LayoutRestore(
            document: Doc(workspaces: [saved]), live: [], endedForGood: ["t1", "t2"], views: [], configs: [])

        XCTAssertTrue(restore.windows.isEmpty)
    }
}
