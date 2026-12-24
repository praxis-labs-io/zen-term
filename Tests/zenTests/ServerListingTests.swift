import ControlProtocol
import Foundation
import LayoutKit
import ServerKit
import XCTest
import ZenTermTestSupport

@testable import zen

final class ServerListingTests: XCTestCase {
    private static let ids = LayoutDocument.ServerIDs(core: "mac-core", byName: ["air": "air-core"])
    private let workspaceKey = UUID()
    private let tabKey = UUID()
    private let airKey = UUID()
    private let airTab = UUID()

    private func terminals() throws -> [ServerTerminal] {
        [
            try ServerTerminal.fixture([
                "address": "t1", "title": "claude", "labels": ["zen.pane": "31"],
                "status": ["state": "blocked", "kind": "permission", "app": "claude", "msg": "Allow?"],
                "foreground": [
                    "pid": 81, "name": "2.1.37", "argv": ["claude"], "cwd": "/private/src/app", "shell": false,
                ],
            ]),
            try ServerTerminal.fixture([
                "address": "t2", "title": "", "labels": ["zen.pane": "32"],
                "foreground": ["pid": 82, "name": "zsh", "argv": ["-zsh"], "cwd": "/src/app", "shell": true],
            ]),
            try ServerTerminal.fixture([
                "address": "t3", "title": "claude",
                "labels": ["zen.pane": "34", "zen.name": "review", "zen.parent": "t1"],
                "foreground": ["pid": 84, "name": "claude", "argv": ["claude"], "cwd": "/src/app", "shell": false],
            ]),
            try ServerTerminal.fixture([
                "address": "air/t7", "title": "npm run dev", "labels": [:],
                "foreground": ["pid": 90, "name": "node", "argv": ["npm"], "cwd": "/home/me/site", "shell": false],
            ]),
        ]
    }

    private func layout(_ terminals: [ServerTerminal], documents: [ServerLayout.Held] = []) -> ServerLayout {
        ServerLayout(
            terminals: terminals, machines: [ServerMachine(id: "air-core", name: "air", state: "connected")],
            documents: documents, caller: "t3", core: "mac-core")
    }

    private var appListing: ListResult {
        ListResult(windows: [
            ListResult.Window(
                id: "w1", key: true,
                workspaces: [
                    ListResult.Workspace(
                        title: "app: feat", folder: "/src/app", configured: true,
                        worktree: ListResult.Worktree(name: "feat", parent: "/src/main"), active: true,
                        tabs: [
                            ListResult.Tab(
                                id: "w1.t3", title: "app", active: true,
                                panes: [
                                    ListResult.Pane(
                                        token: 31, address: "t1", drawer: nil, title: "claude", cwd: "/src/app",
                                        busy: true, process: ListResult.Process(pid: 81, program: "claude"),
                                        agent: ListResult.Agent(
                                            name: "claude", state: .waiting, status: .blocked, kind: .permission,
                                            msg: "Allow?"),
                                        bounds: ListResult.Bounds(x: 0, y: 0, width: 1512, height: 1180)),
                                    ListResult.Pane(
                                        token: 32, address: "t2", drawer: .bottom, title: "", cwd: "/src/app",
                                        busy: false, process: ListResult.Process(pid: 82, program: "zsh"), agent: nil,
                                        bounds: ListResult.Bounds(x: 16, y: 900, width: 2072, height: 300),
                                        boundsIn: .window),
                                    ListResult.Pane(
                                        token: 34, address: "t3", drawer: nil, float: true, title: "claude",
                                        cwd: "/src/app", busy: true,
                                        process: ListResult.Process(pid: 84, program: "claude"),
                                        agent: ListResult.Agent(name: "claude", state: .working), name: "review",
                                        parent: 31, parentAddress: "t1", firstTask: FirstTask(sent: true)),
                                    ListResult.Pane(
                                        token: 35, drawer: nil, title: "vim", cwd: "/src/app", busy: true,
                                        process: ListResult.Process(pid: 85, program: "vim"), agent: nil, name: "notes"),
                                ], size: ListResult.Size(width: 2072, height: 880))
                        ]),
                    ListResult.Workspace(
                        title: "site", folder: "/home/me/site", machine: "air", configured: false, worktree: nil,
                        active: false,
                        tabs: [
                            ListResult.Tab(
                                id: "w1.t4", title: "dev", active: true,
                                panes: [
                                    ListResult.Pane(
                                        token: nil, address: "air/t7", drawer: nil, title: "npm run dev",
                                        cwd: "/home/me/site", busy: true,
                                        process: ListResult.Process(pid: 90, program: "npm"),
                                        agent: nil, tabNamed: true)
                                ])
                        ]),
                ])
        ])
    }

    func test_auxiliaryPaneResolvesItsAppTokenAndAddressOnAnotherMachine() throws {
        let remote = try ServerTerminal.fixture([
            "address": "air/t7", "labels": ["zen.tool": "scratch", "zen.started-by": "mac-core"],
        ])
        let listed = ListResult.Pane(
            token: 57, address: remote.address, drawer: nil, float: true, title: "", cwd: nil, busy: false, agent: nil)
        let view = ViewResult(windows: [
            .init(
                id: "w1", key: true,
                workspaces: [
                    .init(
                        key: UUID(), title: "Work", folder: "/work", machine: "air", configured: false, worktree: nil,
                        active: true,
                        tabs: [
                            .init(key: UUID(), id: "w1.t1", title: "work", active: true, panes: [listed])
                        ])
                ])
        ])
        let panes = ServerPanes(terminals: [remote], live: layout([remote]), shown: view)

        XCTAssertEqual(try panes.pane(.token(57)).address, remote.address)
        XCTAssertEqual(try panes.pane(.name(remote.address)).address, remote.address)
        XCTAssertEqual(panes.listing(remote).token, 57)
    }

    private func view(withTerminalFacts: Bool) -> ViewResult {
        func shown(_ pane: ListResult.Pane) -> ListResult.Pane {
            withTerminalFacts || pane.address == nil
                ? pane : pane.overlaying(token: pane.token, process: nil, name: nil, parent: nil, parentAddress: nil)
        }
        return ViewResult(
            windows: appListing.windows.map { window in
                ViewResult.Window(
                    id: window.id ?? "", key: window.key ?? false,
                    workspaces: window.workspaces.map { workspace in
                        ViewResult.Workspace(
                            key: UUID(), title: workspace.title, folder: workspace.folder, machine: workspace.machine,
                            configured: workspace.configured, worktree: workspace.worktree,
                            active: workspace.active ?? false,
                            tabs: workspace.tabs.map { tab in
                                ViewResult.Tab(
                                    key: UUID(), id: tab.id, title: tab.title, active: tab.active ?? false,
                                    panes: tab.panes.map(shown), size: tab.size)
                            })
                    })
            })
    }

    func test_withTheAppAnswering_listMatchesWhatTheAppListedForTheSameState() throws {
        XCTAssertEqual(ServerListing.list(layout(try terminals()), view: view(withTerminalFacts: true)), appListing)
    }

    func test_withTheAppAnswering_eachTerminalAnswersWhatItRunsAndWhoseItIs() throws {
        XCTAssertEqual(ServerListing.list(layout(try terminals()), view: view(withTerminalFacts: false)), appListing)
    }

    func test_withTheAppAnswering_andNoServerToRead_theAppsFactsStand() throws {
        XCTAssertEqual(ServerListing.list(layout([]), view: view(withTerminalFacts: true)), appListing)
    }

    func test_withNoApp_everyMachinesDocumentListsInOneWindowWithNoIdKeyOrActive() throws {
        let local = LayoutDocument.Workspace(
            key: workspaceKey, folder: "/src/app", configured: true, name: "app", pinnedName: nil,
            worktree: LayoutDocument.Worktree(parentTitle: "main", parentFolder: "/src/main", name: "feat"),
            tabs: [
                LayoutDocument.Tab(
                    key: tabKey, name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: "/src/app", terminal: "t1")),
                    drawers: LayoutDocument.Drawers(bottom: LayoutDocument.Terminal(cwd: "/src/app", terminal: "t2")),
                    floats: [
                        LayoutDocument.Float(pane: LayoutDocument.Terminal(cwd: "/src/app", terminal: "t3")),
                        LayoutDocument.Float(
                            pane: LayoutDocument.Terminal(
                                cwd: "/src/app",
                                record: LayoutDocument.Record(name: "direct", parent: nil, outlivesParent: false))),
                    ])
            ])
        let air = LayoutDocument.Workspace(
            key: airKey, folder: "/home/me/site", configured: false, name: nil, pinnedName: nil, worktree: nil,
            tabs: [
                LayoutDocument.Tab(
                    key: airTab, name: "dev",
                    panes: .leaf(LayoutDocument.Terminal(cwd: "/home/me/site", terminal: "t7")),
                    drawers: LayoutDocument.Drawers(), floats: [])
            ])
        let documents = [
            ServerLayout.held(LayoutDocument(workspaces: [local], core: "mac-core"), on: nil, ids: Self.ids),
            ServerLayout.held(LayoutDocument(workspaces: [air], core: "air-core"), on: "air", ids: Self.ids),
        ]

        let listed = ServerListing.list(layout(try terminals(), documents: documents), view: nil)

        let window = try XCTUnwrap(listed.windows.first)
        XCTAssertEqual(listed.windows.count, 1)
        XCTAssertNil(window.id)
        XCTAssertNil(window.key)
        XCTAssertEqual(window.workspaces.map(\.title), ["app", "site"])
        XCTAssertEqual(window.workspaces.map(\.machine), [nil, "air"])
        XCTAssertEqual(window.workspaces.map(\.active), [nil, nil])
        XCTAssertEqual(window.workspaces[0].worktree, ListResult.Worktree(name: "feat", parent: "/src/main"))
        let tab = try XCTUnwrap(window.workspaces[0].tabs.first)
        XCTAssertEqual(tab.id, tabKey.uuidString, "a tab's key, which close and rename take with no app")
        XCTAssertNil(tab.active)
        XCTAssertEqual(tab.title, "claude", "its first pane's title stands in for the app's")
        XCTAssertEqual(tab.panes.map(\.address), ["t1", "t2", "t3", nil])
        XCTAssertEqual(tab.panes.map(\.token), [31, 32, 34, nil])
        XCTAssertEqual(tab.panes.map(\.drawer), [nil, .bottom, nil, nil])
        XCTAssertEqual(tab.panes.map(\.float), [nil, nil, true, true])
        XCTAssertEqual(tab.panes.map(\.name), [nil, nil, "review", "direct"])
        XCTAssertEqual(tab.panes[2].parent, 31)
        XCTAssertEqual(tab.panes[2].parentAddress, "t1")
        let json = String(decoding: try JSONEncoder().encode(listed), as: UTF8.self)
        XCTAssertFalse(json.contains("bounds"), "nothing draws a pane with no app")
        XCTAssertFalse(json.contains("\"size\""))
        XCTAssertFalse(json.contains("canvas"))
        let airTabListed = try XCTUnwrap(window.workspaces[1].tabs.first)
        XCTAssertEqual(airTabListed.title, "dev")
        XCTAssertEqual(airTabListed.panes.map(\.address), ["air/t7"])
        XCTAssertEqual(airTabListed.panes.first?.tabNamed, true)
    }

    func test_withNoApp_aStoredPageListsAsPage_withItsURLAndName() throws {
        let page = LayoutDocument.Terminal(
            cwd: "/src/app", record: LayoutDocument.Record(name: "spec", parent: 31, outlivesParent: false),
            page: LayoutDocument.Page(url: "http://localhost:3000/", token: 40))
        let local = LayoutDocument.Workspace(
            key: workspaceKey, folder: "/src/app", configured: true, name: "app", pinnedName: nil, worktree: nil,
            tabs: [
                LayoutDocument.Tab(
                    key: tabKey, name: nil,
                    panes: .split(
                        axis: .vertical, ratio: 0.5, a: .leaf(LayoutDocument.Terminal(cwd: "/src/app", terminal: "t1")),
                        b: .leaf(page)),
                    drawers: LayoutDocument.Drawers(), floats: [])
            ])
        let documents = [
            ServerLayout.held(LayoutDocument(workspaces: [local], core: "mac-core"), on: nil, ids: Self.ids)
        ]

        let listed = ServerListing.list(layout(try terminals(), documents: documents), view: nil)

        let panes = try XCTUnwrap(listed.windows.first?.workspaces.first?.tabs.first?.panes)
        XCTAssertEqual(panes.map(\.kind), [nil, "page"], "a stored page listed as a shell")
        XCTAssertEqual(panes.map(\.url), [nil, "http://localhost:3000/"])
        XCTAssertEqual(panes[1].name, "spec")
        XCTAssertNil(panes[1].cwd)
    }

    func test_withNoApp_aStoredDrawerPageListsInItsDrawer() throws {
        let page = LayoutDocument.Terminal(
            cwd: "/src/app", page: LayoutDocument.Page(url: "http://localhost:3000/", token: 40))
        let local = LayoutDocument.Workspace(
            key: workspaceKey, folder: "/src/app", configured: true, name: "app", pinnedName: nil, worktree: nil,
            tabs: [
                LayoutDocument.Tab(
                    key: tabKey, name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: "/src/app", terminal: "t1")),
                    drawers: LayoutDocument.Drawers(right: page), floats: [])
            ])
        let documents = [
            ServerLayout.held(LayoutDocument(workspaces: [local], core: "mac-core"), on: nil, ids: Self.ids)
        ]

        let listed = ServerListing.list(layout(try terminals(), documents: documents), view: nil)

        let panes = try XCTUnwrap(listed.windows.first?.workspaces.first?.tabs.first?.panes)
        XCTAssertEqual(panes.map(\.drawer), [nil, .right])
        XCTAssertEqual(panes.map(\.kind), [nil, "page"])
    }

    func test_withNoApp_aStoredPageListsItsFile_onlyWhenItShowsOne() throws {
        let stored = ["file:///src/app/the%20spec.md", "http://localhost:3000/"].map {
            LayoutDocument.Terminal(cwd: "/src/app", page: LayoutDocument.Page(url: $0, token: 40))
        }
        let local = LayoutDocument.Workspace(
            key: workspaceKey, folder: "/src/app", configured: true, name: "app", pinnedName: nil, worktree: nil,
            tabs: [
                LayoutDocument.Tab(
                    key: tabKey, name: nil,
                    panes: .split(axis: .vertical, ratio: 0.5, a: .leaf(stored[0]), b: .leaf(stored[1])),
                    drawers: LayoutDocument.Drawers(), floats: [])
            ])
        let documents = [
            ServerLayout.held(LayoutDocument(workspaces: [local], core: "mac-core"), on: nil, ids: Self.ids)
        ]

        let listed = ServerListing.list(layout(try terminals(), documents: documents), view: nil)

        let panes = try XCTUnwrap(listed.windows.first?.workspaces.first?.tabs.first?.panes)
        XCTAssertEqual(panes.map(\.file), ["/src/app/the spec.md", nil])
    }

    func test_withNoApp_aTerminalZenStartedThatNoDocumentPlaces_isListedWhereItsLabelsPlaceIt() throws {
        let local = LayoutDocument.Workspace(
            key: workspaceKey, folder: "/src/app", configured: true, name: "app", pinnedName: nil, worktree: nil,
            tabs: [
                LayoutDocument.Tab(
                    key: tabKey, name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: "/src/app", terminal: "t1")),
                    drawers: LayoutDocument.Drawers(), floats: [])
            ])
        let newTab = UUID().uuidString
        func started(_ address: String, _ labels: [String: String]) throws -> ServerTerminal {
            try ServerTerminal.fixture([
                "address": address, "title": address, "cwd": "/src/\(address)", "labels": labels,
            ])
        }
        let all = [
            try terminals()[0],
            try started(
                "t5", ["zen.place": "float", "zen.tab": tabKey.uuidString, "zen.parent": "t1", "zen.name": "tests"]),
            try started("t6", ["zen.place": "tab", "zen.tab": newTab, "zen.workspace": workspaceKey.uuidString]),
            try started("t8", ["zen.place": "tab", "zen.tab": UUID().uuidString, "zen.workspace": UUID().uuidString]),
            try started("t9", [:]),
        ]
        let documents = [
            ServerLayout.held(LayoutDocument(workspaces: [local], core: "mac-core"), on: nil, ids: Self.ids)
        ]

        let window = try XCTUnwrap(ServerListing.list(layout(all, documents: documents), view: nil).windows.first)

        XCTAssertEqual(window.workspaces.map(\.title), ["app", "This Mac"])
        let app = window.workspaces[0]
        XCTAssertEqual(app.tabs.map(\.id), [tabKey.uuidString, newTab])
        XCTAssertEqual(app.tabs[0].panes.map(\.address), ["t1", "t5"], "a float joins the tab its label names")
        XCTAssertEqual(app.tabs[0].panes.map(\.float), [nil, true])
        XCTAssertEqual(app.tabs[0].panes[1].name, "tests")
        XCTAssertEqual(app.tabs[0].panes[1].parentAddress, "t1")
        XCTAssertEqual(app.tabs[1].panes.map(\.address), ["t6"], "a tab opens in the workspace its label names")
        XCTAssertEqual(app.tabs[1].title, "t6")
        XCTAssertEqual(window.workspaces[1].tabs.flatMap(\.panes).map(\.address), ["t8"])
        XCTAssertNil(window.workspaces[1].machine)
        XCTAssertEqual(window.workspaces[1].folder, "/src/t8")
    }

    func test_withNoApp_aNewWorkspaceNoDocumentHoldsYet_isListedAsItsOwn_titledOrByItsFolder_withItsTabs() throws {
        let scratch = UUID().uuidString
        func made(_ address: String, title: String?, place: String = "workspace", workspace: String = UUID().uuidString)
            throws -> ServerTerminal
        {
            var labels = ["zen.place": place, "zen.tab": UUID().uuidString, "zen.workspace": workspace]
            labels["zen.title"] = title
            return try ServerTerminal.fixture([
                "address": address, "title": "", "cwd": "/src/\(address)", "labels": labels,
            ])
        }

        let terminals = [
            try made("t7", title: nil, place: "tab", workspace: scratch),
            try made("t5", title: "scratch", workspace: scratch),
            try made("t6", title: nil),
        ]
        let listed = ServerListing.list(layout(terminals), view: nil)

        let workspaces = try XCTUnwrap(listed.windows.first).workspaces
        XCTAssertEqual(workspaces.map(\.title), ["scratch", "t6"])
        XCTAssertEqual(workspaces.map(\.folder), ["/src/t5", "/src/t6"])
        XCTAssertEqual(workspaces.map(\.configured), [false, false])
        XCTAssertEqual(workspaces.map { $0.tabs.flatMap(\.panes).compactMap(\.address) }, [["t5", "t7"], ["t6"]])
        XCTAssertEqual(try layout(terminals).madeWorkspace("scratch"), scratch)
        XCTAssertEqual(try layout(terminals).madeWorkspace("/src/t5"), scratch)
        XCTAssertNil(try layout(terminals).madeWorkspace("t7"), "a tab's terminal named a workspace")
        let adopted = LayoutDocument.Workspace(
            key: try XCTUnwrap(UUID(uuidString: scratch)), folder: "/src/t5", configured: false, name: "scratch",
            pinnedName: nil, worktree: nil, tabs: [])
        let held = layout(
            terminals, documents: [ServerLayout.Held(machine: nil, document: LayoutDocument(workspaces: [adopted]))])
        XCTAssertNil(try held.madeWorkspace("scratch"), "a workspace an app opened still read as new")
        let twice = layout(terminals + [try made("t8", title: "scratch")])
        XCTAssertThrowsError(try twice.madeWorkspace("scratch"), "two new workspaces of one title gave one key")
    }

    func test_withNoApp_aMachineWhoseWorkspacesAreLeftOut_isNamed() {
        var layout = ServerLayout(
            terminals: [],
            machines: [
                ServerMachine(id: "air-core", name: "air", state: "unreachable"),
                ServerMachine(id: "mini-core", name: "mini", state: "connecting"),
            ],
            documents: [], caller: nil)
        layout.unreadable[nil] = .app("damaged")

        XCTAssertEqual(
            ServerListing.unlisted(layout),
            [
                "air is not connected, so its workspaces aren't listed.",
                "mini is not connected, so its workspaces aren't listed.",
                "This Mac's layout can't be read, so its workspaces aren't listed.",
            ])
    }
}
