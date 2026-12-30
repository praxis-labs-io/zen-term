import Foundation
import LayoutKit
import ServerKit
import TerminalKit
import WorktreeKit
import XCTest
import ZenTermTestSupport
import os

@testable import ZenTerm

final class LayoutRestorePlanTests: XCTestCase {
    private typealias Doc = LayoutDocument

    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = try makeTempDir()
    }

    override func tearDownWithError() throws {
        MachineCommand.runOverrideForTesting = nil
        try super.tearDownWithError()
    }

    private func folder(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.standardizedFileURL
    }

    private func terminal(_ cwd: URL?) -> Doc.Terminal { Doc.Terminal(cwd: cwd?.path, terminal: nil) }

    private func leaf(_ cwd: URL?) -> Doc.Pane { .leaf(terminal(cwd)) }

    private func tab(_ panes: Doc.Pane, floats: [Doc.Float] = []) -> Doc.Tab {
        Doc.Tab(key: UUID(), name: nil, panes: panes, drawers: Doc.Drawers(bottom: nil, right: nil), floats: floats)
    }

    private func workspace(_ folder: URL, tabs: [Doc.Tab]) -> Doc.Workspace {
        Doc.Workspace(
            key: UUID(), folder: folder.path, configured: false, name: nil, pinnedName: nil, worktree: nil, tabs: tabs)
    }

    func test_aRestoredWorktreeWorkspaceFindsItsRepoRoot_runningGitOnTheRestoreQueue() async throws {
        let app = try folder("app")
        let checkout = try folder("app-feature")
        let sub = try folder("app-feature/sub")
        let runner = FakeRunner()
        runner.repo(at: app)
        runner.repo(at: checkout, branch: "feature")
        let queues = OSAllocatedUnfairLock(initialState: [String]())
        MachineCommand.runOverrideForTesting = { invocation in
            queues.withLock { $0.append(String(cString: __dispatch_queue_get_label(nil))) }
            return runner.answer(invocation)
        }
        let saved = Doc.Workspace(
            key: UUID(), folder: sub.path, configured: true, name: nil, pinnedName: nil,
            worktree: Doc.Worktree(parentTitle: "App", parentFolder: app.path, name: "feature"), tabs: [tab(leaf(sub))])

        let restore = await LayoutRestore.resolved(
            document: Doc(workspaces: [saved]), elsewhere: [], live: [], endedForGood: [], removed: [],
            endedParents: [],
            core: nil, views: [], configRoot: try folder("config"))

        let restored = try XCTUnwrap(restore.windows.first?.workspaces.first)
        XCTAssertEqual(restored.origin?.path, checkout, "the checkout is not the repo root of its folder")
        XCTAssertEqual(
            Set(runner.ran.compactMap(\.folder?.standardizedFileURL)), [sub, app],
            "restore did not ask git for both roots")
        XCTAssertEqual(Set(queues.withLock { $0 }), [LayoutRestore.queue.label], "git ran off the restore queue")
    }

    func test_workspacesTheViewStateMissesJoinTheLastWindow() throws {
        let a = workspace(try folder("a"), tabs: [tab(leaf(nil))])
        let b = workspace(try folder("b"), tabs: [tab(leaf(nil))])
        let views = [
            LayoutViewMemory.Window(
                frame: nil, sidebarDocked: true, activeWorkspace: nil,
                workspaces: [LayoutViewMemory.Workspace(key: UUID(), activeTab: nil, tabs: [])]),
            LayoutViewMemory.Window(
                frame: nil, sidebarDocked: false, machineScope: .machine("id-air"), activeWorkspace: a.key,
                workspaces: [LayoutViewMemory.Workspace(key: a.key, activeTab: nil, tabs: [])]),
        ]

        let restore = LayoutRestore(document: Doc(workspaces: [a, b]), live: [], views: views, configs: [])

        XCTAssertEqual(restore.windows.count, 1)
        XCTAssertEqual(restore.windows.first?.workspaces.map(\.layout), [a, b])
        XCTAssertEqual(restore.windows.first?.sidebarDocked, false)
        XCTAssertEqual(restore.windows.first?.machineScope, .machine("id-air"))
    }

    func test_aWindowsWorkspacesFollowTheDocumentsOrder_overTheOrderThisMacLastShowed() throws {
        let a = workspace(try folder("a"), tabs: [tab(leaf(nil))])
        let b = workspace(try folder("b"), tabs: [tab(leaf(nil))])
        let c = workspace(try folder("c"), tabs: [tab(leaf(nil))])
        let views = [
            LayoutViewMemory.Window(
                frame: nil, sidebarDocked: true, activeWorkspace: a.key,
                workspaces: [a, b, c].map { LayoutViewMemory.Workspace(key: $0.key, activeTab: nil, tabs: []) })
        ]

        let restore = LayoutRestore(document: Doc(workspaces: [c, a, b]), live: [], views: views, configs: [])

        XCTAssertEqual(restore.windows.first?.workspaces.map(\.layout), [c, a, b])
        XCTAssertEqual(restore.windows.first?.activeWorkspace, 1, "the active workspace did not follow its new place")
    }

    func test_aRunningTerminalKeepsItsAddressAndTakesItsLabeledToken_andAGoneOneKeepsOnlyItsAddress() throws {
        let app = try folder("app")
        var running = terminal(app)
        running.terminal = "t1"
        running.record = Doc.Record(PaneRecord(name: "tests", parent: 3, labelsPending: true))
        var gone = terminal(app)
        gone.terminal = "t2"
        gone.pane = 5
        gone.record = Doc.Record(PaneRecord(name: "dev", parent: 3, labelsPending: true))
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

    func test_aRunningTerminalNoPaneNames_isAnOrphan_withOrWithoutAPaneLabel_andAScratchWithNoTabOrAToolFloatIsStray()
        throws
    {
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
            LiveTerminal(
                address: "t13", cwd: app.path,
                labels: ServerLabel.forTool("lazygit", tab: tabKey, workspace: saved.key)),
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
        XCTAssertEqual(restore.strayScratch, ["t11", "t13"])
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

    func test_aScratchTerminalIsKeptForItsTab_andSoIsASecondOneForThatTab() throws {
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

        XCTAssertEqual(restore.scratchByTab, [tabKey: [live[0], live[2]], otherKey: [live[1]]])
        XCTAssertEqual(restore.strayScratch, [])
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
        func view(_ tab: Doc.Tab, focused: String) -> LayoutViewMemory.Tab {
            LayoutViewMemory.Tab(key: tab.key, focusedPane: focused, bottomDrawerOpen: true, rightDrawerOpen: false)
        }
        let views = [
            LayoutViewMemory.Window(
                frame: nil, sidebarDocked: true, activeWorkspace: saved.key,
                workspaces: [
                    LayoutViewMemory.Workspace(
                        key: saved.key, activeTab: emptied.key,
                        tabs: [view(split, focused: "t2"), view(emptied, focused: "t7"), view(last, focused: "t9")])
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
        XCTAssertEqual(restored.activeTab, 1, "the closed active tab did not hand off to the one after it")
        XCTAssertEqual(
            restored.layout.tabs.map(restored.focusedPane(of:)), [1, 0],
            "the closed focused pane did not hand off to the one after it")
        XCTAssertEqual(restore.closedWithTab, ["t8"])
        XCTAssertEqual(restore.orphans, [])
    }

    func test_aRecipesMainPaneWhoseProgramEndedForGoodStays_withNoTerminal_soItsCommandReruns() throws {
        let app = try folder("app")
        var recipe = tab(.split(axis: .vertical, ratio: 0.5, a: .leaf(at("t1")), b: .leaf(at("t2"))))
        recipe.recipe = Doc.Recipe(tab: 0, mainPane: 1)
        let saved = workspace(app, tabs: [recipe])

        let restore = LayoutRestore(
            document: Doc(workspaces: [saved]), elsewhere: [], live: [], endedForGood: ["t1", "t2"], views: [],
            configs: [])

        let tab = try XCTUnwrap(restore.windows.first?.workspaces.first?.layout.tabs.first)
        XCTAssertEqual(tab.panes, .leaf(Doc.Terminal(cwd: "/", terminal: nil)))
        XCTAssertEqual(tab.recipe, Doc.Recipe(tab: 0, mainPane: 0))
    }

    func test_aFocusedRecipeMainPaneWhoseProgramEndedForGood_keepsTheFocus() throws {
        let app = try folder("app")
        var recipe = tab(.split(axis: .vertical, ratio: 0.5, a: .leaf(at("t1")), b: .leaf(at("t2"))))
        recipe.recipe = Doc.Recipe(tab: 0, mainPane: 1)
        let saved = workspace(app, tabs: [recipe])
        let views = [
            LayoutViewMemory.Window(
                frame: nil, sidebarDocked: true, activeWorkspace: saved.key,
                workspaces: [
                    LayoutViewMemory.Workspace(
                        key: saved.key, activeTab: recipe.key,
                        tabs: [
                            LayoutViewMemory.Tab(
                                key: recipe.key, focusedPane: "t2", bottomDrawerOpen: false, rightDrawerOpen: false)
                        ])
                ])
        ]

        let restore = LayoutRestore(
            document: Doc(workspaces: [saved]), live: running("t1"), endedForGood: ["t2"], views: views, configs: [])

        let restored = try XCTUnwrap(restore.windows.first?.workspaces.first)
        XCTAssertEqual(restored.layout.tabs.map(restored.focusedPane(of:)), [1], "focus left the pane that reruns")
    }

    private func page(_ name: String, token: Int, parent: Int?, outlivesParent: Bool = false) -> Doc.Terminal {
        let record = PaneRecord(
            name: name, parentAddress: parent.map { "id-mac/t\($0)" }, outlivesParent: outlivesParent)
        return Doc.Terminal(
            cwd: "/", record: record, page: Doc.Page(url: "http://localhost:3000/\(name)", token: token))
    }

    func test_aPageWhoseParentEndedCloses_andEveryOtherKeepsItsURLAndRecord() throws {
        let app = try folder("app")
        var pages = tab(
            .split(
                axis: .vertical, ratio: 0.5, a: .leaf(at("t1")),
                b: .split(
                    axis: .horizontal, ratio: 0.5, a: .leaf(page("orphan", token: 40, parent: 9)),
                    b: .split(
                        axis: .horizontal, ratio: 0.5, a: .leaf(page("child", token: 41, parent: 3)),
                        b: .split(
                            axis: .horizontal, ratio: 0.5, a: .leaf(page("free", token: 42, parent: nil)),
                            b: .leaf(page("outlives", token: 43, parent: 9, outlivesParent: true)))))))
        pages.recipe = Doc.Recipe(tab: 0, mainPane: 4)
        let alone = tab(.leaf(page("alone", token: 44, parent: 9)))
        let survivingTab = tab(.leaf(page("kept-tab", token: 45, parent: 9, outlivesParent: true)))
        var withDrawers = tab(.leaf(at("t1")))
        withDrawers.drawers = Doc.Drawers(
            bottom: page("closed-drawer", token: 46, parent: 9),
            right: page("kept-drawer", token: 47, parent: 9, outlivesParent: true))
        let saved = workspace(app, tabs: [pages, alone, survivingTab, withDrawers])
        let live = [LiveTerminal(address: "t1", cwd: "/", labels: [ServerLabel.pane: "3"])]

        let restore = LayoutRestore(
            document: Doc(workspaces: [saved]), live: live, endedParents: ["id-mac/t9"], views: [], configs: [])

        let tabs = try XCTUnwrap(restore.windows.first?.workspaces.first?.layout.tabs)
        XCTAssertEqual(
            tabs.map(\.key), [pages.key, survivingTab.key, withDrawers.key],
            "a tab outlived its only page, whose parent ended, or an outlive-parent tab did not survive")
        let restored = try XCTUnwrap(tabs.first)
        XCTAssertEqual(
            restored.panes.terminals.map(\.record?.name), [nil, "child", "free", "outlives"],
            "a page whose parent ended stayed, or one that should stay lost its record")
        XCTAssertEqual(
            restored.panes.terminals.compactMap(\.page?.url),
            ["child", "free", "outlives"].map { "http://localhost:3000/\($0)" })
        XCTAssertEqual(restored.panes.terminals.compactMap(\.page?.token), [41, 42, 43])
        XCTAssertEqual(restored.recipe, Doc.Recipe(tab: 0, mainPane: 3), "the main pane's position was not remapped")
        let keptTab = try XCTUnwrap(tabs.first { $0.key == survivingTab.key })
        XCTAssertEqual(keptTab.panes.terminals.first?.record?.outlivesParent, true)
        let drawerTab = try XCTUnwrap(tabs.first { $0.key == withDrawers.key })
        XCTAssertNil(drawerTab.drawers.bottom)
        XCTAssertEqual(drawerTab.drawers.right?.record?.name, "kept-drawer")
        XCTAssertEqual(drawerTab.drawers.right?.record?.outlivesParent, true)
    }

    func test_aLayoutWhoseEveryPaneEndedForGoodRestoresNoWindow() throws {
        let saved = workspace(try folder("app"), tabs: [tab(.leaf(at("t1"))), tab(.leaf(at("t2")))])

        let restore = LayoutRestore(
            document: Doc(workspaces: [saved]), elsewhere: [], live: [], endedForGood: ["t1", "t2"], views: [],
            configs: [])

        XCTAssertTrue(restore.windows.isEmpty)
    }

    func test_theViewFindsItsTabsByKey_andTheFocusedPaneByAddress_afterAnotherMacInsertsATab() throws {
        let app = try folder("app")
        let split = tab(.split(axis: .vertical, ratio: 0.5, a: .leaf(at("t1")), b: .leaf(at("t2"))))
        let other = tab(.leaf(at("t3")))
        let inserted = tab(.leaf(at("t4")))
        let saved = workspace(app, tabs: [inserted, split, other])
        let view = LayoutViewMemory.Workspace(
            key: saved.key, activeTab: split.key,
            tabs: [
                LayoutViewMemory.Tab(key: split.key, focusedPane: "t2", bottomDrawerOpen: true, rightDrawerOpen: false),
                LayoutViewMemory.Tab(key: other.key, focusedPane: "t3", bottomDrawerOpen: false, rightDrawerOpen: true),
            ])

        let restore = LayoutRestore(
            document: Doc(workspaces: [saved]), live: running("t1", "t2", "t3", "t4"),
            views: [
                LayoutViewMemory.Window(
                    frame: nil, sidebarDocked: false, activeWorkspace: saved.key, workspaces: [view])
            ], configs: [])

        let restored = try XCTUnwrap(restore.windows.first?.workspaces.first)
        XCTAssertEqual(restored.activeTab, 1, "the active tab moved with the inserted one")
        XCTAssertEqual(restored.layout.tabs.map(restored.focusedPane(of:)), [0, 1, 0])
        XCTAssertEqual(restored.layout.tabs.map { restored.view(of: $0)?.rightDrawerOpen }, [nil, false, true])
    }

    func test_aSchemaOneLayoutAndViewMigrate_toTheSameWindowsTabsAndPanesAsSchemaTwo() throws {
        let app = try folder("app")
        let docs = try folder("docs")
        var split = tab(.split(axis: .vertical, ratio: 0.3, a: .leaf(at("t1")), b: .leaf(at("t2"))))
        split.drawers = Doc.Drawers(bottom: at("t3"), right: nil)
        let logs = tab(.leaf(at("t4")))
        let repo = workspace(app, tabs: [split, logs])
        let notes = workspace(docs, tabs: [tab(.leaf(at("t5")))])
        let current = Doc(workspaces: [repo, notes], core: "c1")
        let keyed: [LayoutViewMemory.Window] = [
            LayoutViewMemory.Window(
                frame: CGRect(x: 10, y: 20, width: 800, height: 600), sidebarDocked: false, activeWorkspace: repo.key,
                workspaces: [
                    LayoutViewMemory.Workspace(
                        key: repo.key, activeTab: logs.key,
                        tabs: [
                            LayoutViewMemory.Tab(
                                key: split.key, focusedPane: "t2", bottomDrawerOpen: true, rightDrawerOpen: false),
                            LayoutViewMemory.Tab(
                                key: logs.key, focusedPane: "t4", bottomDrawerOpen: false, rightDrawerOpen: false),
                        ])
                ]),
            LayoutViewMemory.Window(
                frame: nil, sidebarDocked: true, activeWorkspace: notes.key,
                workspaces: [
                    LayoutViewMemory.Workspace(
                        key: notes.key, activeTab: notes.tabs[0].key,
                        tabs: [
                            LayoutViewMemory.Tab(
                                key: notes.tabs[0].key, focusedPane: "t5", bottomDrawerOpen: false,
                                rightDrawerOpen: false)
                        ])
                ]),
        ]
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: current.encoded()) as? [String: Any])
        var workspaces = try XCTUnwrap(object["workspaces"] as? [[String: Any]])
        workspaces.insert(
            [
                "key": UUID().uuidString, "folder": "/", "host": "box", "configured": false,
                "tabs": workspaces[1]["tabs"]!,
            ],
            at: 1)
        object["workspaces"] = workspaces
        object["schema"] = 1
        let schemaOne = try JSONSerialization.data(withJSONObject: object)
        let byPosition: [LayoutViewMemory.SchemaOne.Window] = [
            LayoutViewMemory.SchemaOne.Window(
                frame: CGRect(x: 10, y: 20, width: 800, height: 600), sidebarDocked: false, activeWorkspace: repo.key,
                workspaces: [
                    LayoutViewMemory.SchemaOne.Workspace(
                        key: repo.key, activeTab: 1,
                        tabs: [
                            LayoutViewMemory.SchemaOne.Tab(
                                focusedPane: 1, bottomDrawerOpen: true, rightDrawerOpen: false),
                            LayoutViewMemory.SchemaOne.Tab(
                                focusedPane: 0, bottomDrawerOpen: false, rightDrawerOpen: false),
                        ])
                ]),
            LayoutViewMemory.SchemaOne.Window(
                frame: nil, sidebarDocked: true, activeWorkspace: notes.key,
                workspaces: [
                    LayoutViewMemory.SchemaOne.Workspace(
                        key: notes.key, activeTab: 0,
                        tabs: [
                            LayoutViewMemory.SchemaOne.Tab(
                                focusedPane: 0, bottomDrawerOpen: false, rightDrawerOpen: false)
                        ])
                ]),
        ]
        let live = running("t1", "t2", "t3", "t4", "t5")

        guard case .document(let migrated) = LayoutDocument.read(schemaOne) else {
            return XCTFail("the schema 1 document did not migrate")
        }
        let fromSchemaOne = LayoutRestore(
            document: migrated, live: live, core: "c1",
            views: LayoutViewMemory.Saved.byPosition(byPosition).windows(in: migrated), configs: [])
        let fromSchemaTwo = LayoutRestore(
            document: current, live: live, core: "c1", views: LayoutViewMemory.Saved.keyed(keyed).windows(in: current),
            configs: [])

        XCTAssertEqual(migrated, current, "the migration changed more than the host workspace")
        XCTAssertEqual(fromSchemaOne.windows.count, 2)
        XCTAssertEqual(fromSchemaOne.windows.map(\.frame), fromSchemaTwo.windows.map(\.frame))
        XCTAssertEqual(fromSchemaOne.windows.map(\.sidebarDocked), fromSchemaTwo.windows.map(\.sidebarDocked))
        XCTAssertEqual(fromSchemaOne.windows.map(\.activeWorkspace), fromSchemaTwo.windows.map(\.activeWorkspace))
        func shown(_ restore: LayoutRestore) -> [[Doc.Workspace]] {
            restore.windows.map { $0.workspaces.map(\.layout) }
        }
        XCTAssertEqual(shown(fromSchemaOne), shown(fromSchemaTwo))
        XCTAssertEqual(shown(fromSchemaOne), [[repo], [notes]])
        func views(_ restore: LayoutRestore) -> [[LayoutViewMemory.Workspace?]] {
            restore.windows.map { $0.workspaces.map(\.view) }
        }
        XCTAssertEqual(views(fromSchemaOne), views(fromSchemaTwo), "the view state converted by position differs")
        let restoredRepo = try XCTUnwrap(fromSchemaOne.windows.first?.workspaces.first)
        XCTAssertEqual(restoredRepo.activeTab, 1)
        XCTAssertEqual(restoredRepo.layout.tabs.map(restoredRepo.focusedPane(of:)), [1, 0])
    }
}
