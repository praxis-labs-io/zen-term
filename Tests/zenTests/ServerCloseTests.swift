import ControlProtocol
import LayoutKit
import ServerKit
import XCTest

@testable import zen

final class ServerCloseTests: XCTestCase {
    private actor Effects {
        var document: LayoutDocument
        var log: [String] = []

        init(_ document: LayoutDocument) { self.document = document }

        func read() throws -> ServerDocument { ServerDocument(json: try document.encoded(), version: 1) }

        func write(_ json: Data) throws {
            document = try LayoutDocument.decode(json)
            log.append("write")
        }

        func kill(_ address: String) { log.append("kill \(address)") }
    }

    private func run(_ close: ServerClose, in layout: ServerLayout, stored: LayoutDocument? = nil) async throws
        -> Effects
    {
        let effects = Effects(stored ?? layout.documents[0].document)
        let store = LayoutStore(read: { try await effects.read() }, write: { json, _ in try await effects.write(json) })
        try await close.run(in: layout, force: true, store: { _ in store }, kill: { await effects.kill($0) })
        return effects
    }
    private let workspaceKey = UUID()
    private let firstTab = UUID()
    private let secondTab = UUID()

    private func leaf(_ address: String, _ token: Int) -> LayoutDocument.Pane {
        .leaf(LayoutDocument.Terminal(cwd: "/src/app", terminal: address, pane: token))
    }

    private func layout(
        _ terminals: [ServerTerminal], caller: String? = nil, offline: [String] = [], connected: [String] = []
    ) -> ServerLayout {
        let tabs = [
            LayoutDocument.Tab(
                key: firstTab, name: nil,
                panes: .split(axis: .horizontal, ratio: 0.5, a: leaf("t1", 31), b: leaf("t2", 32)),
                drawers: LayoutDocument.Drawers(bottom: LayoutDocument.Terminal(cwd: nil, terminal: "t3", pane: 33)),
                floats: []),
            LayoutDocument.Tab(
                key: secondTab, name: nil, panes: leaf("t4", 34), drawers: LayoutDocument.Drawers(), floats: []),
        ]
        let workspace = LayoutDocument.Workspace(
            key: workspaceKey, folder: "/src/app", configured: true, name: "app", pinnedName: nil, worktree: nil,
            tabs: tabs)
        return ServerLayout(
            terminals: terminals,
            machines: offline.map { ServerMachine(id: "id-\($0)", name: $0, state: "unreachable") }
                + connected.map { ServerMachine(id: "id-\($0)", name: $0, state: "connected") },
            documents: [ServerLayout.Held(machine: nil, document: LayoutDocument(workspaces: [workspace]))],
            caller: caller, core: "mac-core")
    }

    private func pane(
        _ address: String, _ token: Int, title: String = "", busy: Bool = false, labels: [String: String] = [:]
    ) throws -> ServerTerminal {
        try ServerTerminal.fixture([
            "address": address, "title": title,
            "labels": labels.merging(["zen.pane": String(token)]) { first, _ in first },
            "foreground": ["pid": 50, "name": busy ? "npm" : "zsh", "argv": [], "cwd": "/src/app", "shell": !busy],
        ])
    }

    private func family() throws -> [ServerTerminal] {
        [
            try pane("t1", 31, title: "npm run dev", busy: true),
            try pane("t2", 32, busy: true, labels: ["zen.name": "review", "zen.parent": "t1"]),
            try pane("t3", 33),
            try pane("t4", 34, labels: ["zen.parent": "t2"]),
            try pane("t5", 35, labels: ["zen.parent": "t1", "zen.outlive-parent": "true"]),
            try ServerTerminal.fixture([
                "address": "t6", "title": "Scratch", "labels": ["zen.tool": "scratch", "zen.tab": firstTab.uuidString],
                "foreground": ["pid": 51, "name": "vim", "argv": [], "cwd": "/", "shell": false],
            ]),
        ]
    }

    func test_aBusyPane_isRefusedInTheAppsWords_withTheHelpersThatCloseWithIt() throws {
        let layout = layout(try family())

        let close = try ServerClose.pane(try layout.pane(31), in: layout)

        XCTAssertEqual(close.ending.map(\.address), ["t4", "t2", "t1"], "helpers first, and not one run to outlive it")
        XCTAssertEqual(close.refusal?.message, "Closing pane 31 would stop review and npm run dev.")
        XCTAssertThrowsError(try close.check(in: layout, force: false))
        XCTAssertNoThrow(try close.check(in: layout, force: true))
    }

    func test_aParentClosingItsHelper_isNotRefusedOverTheHelpersWork() throws {
        let layout = layout(try family(), caller: "t1")

        let close = try ServerClose.pane(try layout.pane(.name("review")), in: layout)

        XCTAssertNil(close.refusal)
    }

    func test_aDrawer_isLeftOpen() throws {
        let layout = layout(try family())

        XCTAssertThrowsError(try ServerClose.pane(try layout.pane(33), in: layout)) { error in
            XCTAssertEqual(
                error as? ZenFailure, .app("Pane 33 is a drawer, which pane.close leaves open. (bad_request)"))
        }
    }

    func test_aTabClose_endsItsPanesDrawerAndToolFloat_andHelpersInOtherTabs() throws {
        let layout = layout(try family(), caller: "t2")

        let close = ServerClose.tab(try layout.tab(nil), in: layout)

        XCTAssertEqual(Set(close.ending.map(\.address)), ["t1", "t2", "t3", "t4", "t6"])
        XCTAssertEqual(
            close.refusal?.message, "Closing tab \(firstTab.uuidString) would stop npm run dev, review and Scratch.")
    }

    func test_aWorkspaceClose_endsEveryTab_namedByItsTitle() throws {
        let layout = layout(try family())

        let close = ServerClose.workspace(try layout.workspace("/src/app/"), in: layout)

        XCTAssertEqual(Set(close.ending.map(\.address)), ["t1", "t2", "t3", "t4", "t6"])
        XCTAssertTrue(close.refusal?.message.hasPrefix("Closing workspace app would close the window and stop") == true)
    }

    func test_aPaneOnAnOfflineMachine_isRefusedInTheGatesWords() throws {
        XCTAssertThrowsError(try layout([], offline: ["air"]).pane(.name("air/t9"))) { error in
            XCTAssertEqual(error as? ZenFailure, .app("air is not connected, so its workspaces can't change."))
        }
    }

    func test_aTabOrWorkspaceNoDocumentHolds_whileAMachineIsOffline_isRefusedInTheGatesWords() throws {
        let offline = layout([], offline: ["air"])

        XCTAssertThrowsError(try offline.tab(UUID().uuidString)) { error in
            XCTAssertEqual(error as? ZenFailure, .app("air is not connected, so its workspaces can't change."))
        }
        XCTAssertThrowsError(try offline.workspace("/src/api")) { error in
            XCTAssertEqual(error as? ZenFailure, .app("air is not connected, so its workspaces can't change."))
        }
        XCTAssertThrowsError(try layout([], offline: ["air", "pro"]).workspace("api")) { error in
            XCTAssertEqual(
                error as? ZenFailure, .app("air and pro are not connected, so their workspaces can't change."))
        }
        XCTAssertEqual(try offline.workspace("/src/app").workspace.key, workspaceKey)
    }

    func test_aTabOrWorkspaceNoDocumentHolds_withNoMachineOffline_isNotFound() throws {
        let key = UUID().uuidString
        XCTAssertThrowsError(try layout([]).tab(key)) { error in
            XCTAssertEqual(error as? ZenFailure, .app("There is no tab \(key). (not_found)"))
        }
    }

    func test_theCallersOwnPane_endsLast_afterTheDocumentDropsIt() async throws {
        let layout = layout(try family(), caller: "t1")

        let effects = try await run(try ServerClose.pane(try layout.pane(nil), in: layout), in: layout)

        let log = await effects.log
        XCTAssertEqual(log.first, "write")
        XCTAssertEqual(log.last, "kill t1")
        XCTAssertEqual(log.count, 4, "\(log)")
    }

    func test_aTabsLastPane_closesItsTab_withTheTabsToolFloat() throws {
        let terminals = [
            try pane("t4", 34),
            try ServerTerminal.fixture([
                "address": "t7", "title": "", "labels": ["zen.tool": "scratch", "zen.tab": secondTab.uuidString],
                "foreground": ["pid": 52, "name": "make", "argv": [], "cwd": "/", "shell": false],
            ]),
        ]
        let layout = layout(terminals)

        let close = try ServerClose.pane(try layout.pane(34), in: layout)

        XCTAssertEqual(Set(close.ending.map(\.address)), ["t4", "t7"])
        XCTAssertEqual(close.keyed?.key, .tab(secondTab))
        XCTAssertEqual(close.refusal?.message, "Closing pane 34 would stop scratch.")
    }

    func test_aClosedTab_leavesTheDocumentByItsKey_whenItsPaneHasNoLiveTerminal() async throws {
        let layout = layout([])

        let effects = try await run(ServerClose.tab(try layout.tab(secondTab.uuidString), in: layout), in: layout)

        let tabs = await effects.document.workspaces.flatMap(\.tabs).map(\.key)
        XCTAssertEqual(tabs, [firstTab])
    }

    func test_theWindowsLastTabOrWorkspace_isRefused_unlessAnotherDocumentHoldsOne() throws {
        let alone = layout([try pane("t4", 34)])
        let lastTab = ServerLayout(
            terminals: alone.terminals, machines: [],
            documents: [ServerLayout.Held(machine: nil, document: alone.documents[0].document.removingTab(firstTab))],
            caller: nil)

        let tab = ServerClose.tab(try lastTab.tab(secondTab.uuidString), in: lastTab)
        let pane = try ServerClose.pane(try lastTab.pane(34), in: lastTab)
        let workspace = ServerClose.workspace(try alone.workspace("app"), in: alone)

        XCTAssertEqual(tab.refusal?.message, "Closing tab \(secondTab.uuidString) would close the window.")
        XCTAssertEqual(pane.refusal?.message, "Closing pane 34 would close the window.")
        XCTAssertEqual(workspace.refusal?.message, "Closing workspace app would close the window.")
        XCTAssertNil(ServerClose.tab(try alone.tab(secondTab.uuidString), in: alone).refusal)
        let other = LayoutDocument.Workspace(
            key: UUID(), folder: "/src/api", configured: false, name: nil, pinnedName: nil, worktree: nil,
            tabs: [LayoutDocument.Tab(key: UUID(), name: nil, panes: leaf("t9", 39), drawers: .init(), floats: [])])
        let twoMachines = ServerLayout(
            terminals: alone.terminals, machines: [],
            documents: alone.documents + [
                ServerLayout.Held(machine: "air", document: LayoutDocument(workspaces: [other]))
            ],
            caller: nil)
        XCTAssertNil(ServerClose.workspace(try twoMachines.workspace("app"), in: twoMachines).refusal)
    }

    func test_aTokenIsThisMacs_soAnotherMachinesPaneAndHelpersOfTheSameTokenStay() throws {
        let terminals = [
            try pane("air/t9", 31), try pane("t1", 31),
            try pane("air/t12", 36, busy: true, labels: ["zen.parent": "t1"]),
        ]
        let layout = layout(terminals, connected: ["air"])

        let close = try ServerClose.pane(try layout.pane(31), in: layout)

        XCTAssertEqual(close.ending.map(\.address), ["t1"])
    }

    func test_aParentLabelNamesItsAddress_andAnotherMachinesParentByItsServersID() throws {
        let terminals = [
            try pane("t1", 31), try pane("air/t9", 39),
            try pane("air/t12", 36, busy: true, labels: ["zen.parent": "mac-core/t1"]),
            try pane("t6", 37, busy: true, labels: ["zen.parent": "id-air/t9"]),
            try pane("air/t13", 38, busy: true, labels: ["zen.parent": "t9"]),
        ]
        let layout = layout(terminals, connected: ["air"])

        XCTAssertEqual(try ServerClose.pane(try layout.pane(31), in: layout).ending.map(\.address), ["air/t12", "t1"])
        XCTAssertEqual(
            Set(try ServerClose.pane(try layout.pane(.name("air/t9")), in: layout).ending.map(\.address)),
            ["t6", "air/t13", "air/t9"])
    }

    func test_aNameThatIsAnotherPanesAddress_isAmbiguous_namingBoth() throws {
        let terminals = [try pane("t1", 31, labels: ["zen.name": "t7"]), try pane("t7", 37), try pane("t2", 32)]
        let layout = layout(terminals)

        XCTAssertThrowsError(try layout.pane(.name("t7"))) { error in
            XCTAssertEqual(
                error as? ZenFailure, .app("t7 is the name of pane 31 and the address of pane 37. (ambiguous)"))
        }
        XCTAssertEqual(try layout.pane(.name("t2")).address, "t2")
    }

    func test_aTabThatGainedAPaneSinceTheRead_isRefused_beforeAnyKill() async throws {
        let layout = layout([try pane("t4", 34)])
        var workspace = layout.documents[0].document.workspaces[0]
        workspace.tabs[1].panes = .split(axis: .vertical, ratio: 0.5, a: leaf("t4", 34), b: leaf("t11", 41))
        let stored = LayoutDocument(workspaces: [workspace])
        let close = ServerClose.tab(try layout.tab(secondTab.uuidString), in: layout)

        do {
            _ = try await run(close, in: layout, stored: stored)
            XCTFail("closed a tab that changed")
        } catch let failure as ZenFailure {
            XCTAssertTrue(failure.message.hasPrefix("The layout changed while zen was closing tab"), failure.message)
        }
    }

    func test_aPaneOnAMachineWhoseLayoutCantBeRead_isRefused_beforeAnyKill() async throws {
        var layout = layout([try pane("t9", 39)])
        layout.unreadable = [nil]
        let close = try ServerClose.pane(try layout.pane(39), in: layout)

        do {
            let effects = try await run(close, in: layout)
            XCTFail("closed it: \(await effects.log)")
        } catch let failure as ZenFailure {
            XCTAssertEqual(failure.message, "This Mac's layout can't be read, so zen can't close its panes. (refused)")
        }
    }

    func test_aClosedTabLeavesTheDocument_soAnAppAttachingLaterDoesNotStartItAgain() throws {
        let layout = layout(try family())
        let close = ServerClose.tab(try layout.tab(firstTab.uuidString), in: layout)

        let closed = close.closedAddresses(in: layout)
        let left = layout.documents[0].document.removingTerminals(closed[nil] ?? [])

        XCTAssertEqual(closed[nil], ["t1", "t2", "t3", "t4"])
        XCTAssertTrue(left.workspaces.isEmpty, "the helper in the second tab closed with its parent, emptying it")
    }

    func test_aClosedPaneCollapsesItsSplit_andKeepsItsTab() {
        let tree = LayoutDocument.Pane.split(axis: .horizontal, ratio: 0.5, a: leaf("t1", 31), b: leaf("t2", 32))

        XCTAssertEqual(tree.removing(["t2"]), leaf("t1", 31))
        XCTAssertNil(tree.removing(["t1", "t2"]))
    }

    func test_aNameReachesTheCallersOwnHelperFirst_elseItIsAmbiguous() throws {
        let terminals = [
            try pane("t1", 31), try pane("t2", 32, labels: ["zen.name": "tests", "zen.parent": "t1"]),
            try pane("t8", 38, labels: ["zen.name": "tests", "zen.parent": "t6"]),
        ]

        XCTAssertEqual(try layout(terminals, caller: "t1").pane(.name("tests")).address, "t2")
        XCTAssertThrowsError(try layout(terminals).pane(.name("tests"))) { error in
            XCTAssertEqual(error as? ZenFailure, .app("2 panes are named tests. (ambiguous)"))
        }
    }

    func test_aWindowTabAddress_needsTheApp() throws {
        XCTAssertThrowsError(try layout([]).tab("w1.t3")) { error in
            XCTAssertEqual((error as? ZenFailure)?.exitCode, ZenFailure.noInstanceCode)
        }
    }
}
