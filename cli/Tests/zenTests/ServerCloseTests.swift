import ControlProtocol
import LayoutKit
import ServerKit
import XCTest
import ZenTermTestSupport

@testable import zen

final class ServerCloseTests: XCTestCase {
    private actor Effects {
        var documents: [String: LayoutDocument]
        var log: [String] = []

        init(_ documents: [String: LayoutDocument]) { self.documents = documents }

        var document: LayoutDocument { documents["mac"] ?? LayoutDocument(workspaces: []) }

        func read(_ machine: String) throws -> ServerDocument {
            ServerDocument(json: try (documents[machine] ?? LayoutDocument(workspaces: [])).encoded(), version: 1)
        }

        func write(_ json: Data, _ machine: String) throws {
            documents[machine] = try LayoutDocument.decode(json)
            log.append("write \(machine)")
        }

        func kill(_ address: String, by caller: String?, unreachable: Set<String>) throws {
            log.append("kill \(address)" + (caller.map { " by \($0)" } ?? ""))
            if unreachable.contains(address) {
                throw ServerError.refused(
                    kind: address.hasPrefix("air/") ? "needs_update" : "unavailable", message: "air", removed: false)
            }
        }
    }

    private func run(
        _ close: ServerClose, in layout: ServerLayout, stored: [String: LayoutDocument]? = nil,
        unreachable: Set<String> = []
    ) async throws -> Effects {
        let held = layout.documents.map { held in
            (held.machine ?? "mac", held.document.stored(on: held.machine, core: held.document.core, ids: layout.ids))
        }
        let effects = Effects(stored ?? Dictionary(held) { first, _ in first })
        try await close.run(
            in: layout, force: true,
            store: { machine in
                LayoutStore(
                    read: { try await effects.read(machine ?? "mac") },
                    write: { json, _ in try await effects.write(json, machine ?? "mac") })
            }, kill: { try await effects.kill($0, by: $1, unreachable: unreachable) })
        return effects
    }
    private let workspaceKey = UUID()
    private let firstTab = UUID()
    private let secondTab = UUID()

    private func leaf(_ address: String, _ token: Int) -> LayoutDocument.Pane {
        .leaf(LayoutDocument.Terminal(cwd: "/src/app", terminal: address, pane: token))
    }

    private func layout(
        _ terminals: [ServerTerminal], caller: String? = nil, offline: [String] = [], connected: [String] = [],
        floats: [String] = []
    ) -> ServerLayout {
        let tabs = [
            LayoutDocument.Tab(
                key: firstTab, name: nil,
                panes: .split(axis: .horizontal, ratio: 0.5, a: leaf("t1", 31), b: leaf("t2", 32)),
                drawers: LayoutDocument.Drawers(bottom: LayoutDocument.Terminal(cwd: nil, terminal: "t3", pane: 33)),
                floats: floats.map { LayoutDocument.Float(pane: LayoutDocument.Terminal(cwd: "/", terminal: $0)) }),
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

        XCTAssertEqual(
            Set(close.ending.map(\.address)), ["t1", "t2", "t3", "t4", "t6"],
            "its helpers, not one run to outlive it, and the tabs they empty")
        XCTAssertEqual(
            close.refusal?.message, "Closing pane t1 would close the window and stop npm run dev, review and Scratch.")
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
                error as? ZenFailure, .app("Pane t3 is a drawer, which pane.close leaves open. (bad_request)"))
        }
    }

    func test_aTabClose_endsItsPanesDrawerAndToolFloat_andHelpersInOtherTabs() throws {
        let layout = layout(try family(), caller: "t2")

        let close = try ServerClose.tab(nil, in: layout)

        XCTAssertEqual(Set(close.ending.map(\.address)), ["t1", "t2", "t3", "t4", "t6"])
        XCTAssertEqual(
            close.refusal?.message,
            "Closing tab \(firstTab.uuidString) would close the window and stop npm run dev, review and Scratch.")
    }

    func test_aTabOrWorkspaceCloseWithNoTarget_outsideAPane_asksForOne() throws {
        for caller in [nil, "t99"] {
            let layout = layout(try family(), caller: caller)
            XCTAssertThrowsError(try ServerClose.tab(nil, in: layout)) {
                XCTAssertEqual(
                    $0 as? ZenFailure,
                    .app("Name the tab to close: outside a pane, zen has no tab of its own. (bad_request)"))
                XCTAssertEqual(($0 as? ZenFailure)?.exitCode, 1)
            }
            XCTAssertThrowsError(try ServerClose.workspace(nil, in: layout)) {
                XCTAssertEqual(
                    $0 as? ZenFailure,
                    .app("Name the workspace to close: outside a pane, zen has no workspace of its own. (bad_request)"))
            }
        }
        let inAPane = layout(try family(), caller: "t4")
        XCTAssertEqual(try ServerClose.tab(nil, in: inAPane).name, "tab \(secondTab.uuidString)")
        XCTAssertEqual(try ServerClose.workspace(nil, in: inAPane).name, "workspace app")
    }

    func test_aWorkspaceClose_endsEveryTab_namedByItsTitle() throws {
        let layout = layout(try family())

        let close = try ServerClose.workspace("/src/app/", in: layout)

        XCTAssertEqual(Set(close.ending.map(\.address)), ["t1", "t2", "t3", "t4", "t6"])
        XCTAssertTrue(close.refusal?.message.hasPrefix("Closing workspace app would close the window and stop") == true)
    }

    func test_aPaneOnAnOfflineMachine_isRefusedInTheGatesWords() throws {
        XCTAssertThrowsError(try layout([], offline: ["air"]).pane(.name("air/t9"))) { error in
            XCTAssertEqual(error as? ZenFailure, .app("air is not connected, so its workspaces can't change."))
        }
    }

    func test_aHelperOnAnOfflineMachine_isRefusedWhileBusy_andWithForceLeavesTheLayout() async throws {
        var layout = layout(
            [try pane("t1", 31), try pane("t2", 32), try pane("t3", 33), try pane("t4", 34)], offline: ["air"],
            floats: ["air/t9"])
        layout.offline = [
            try pane("air/t9", 9, busy: true, labels: ["zen.name": "review", "zen.parent": "mac-core/t1"])
        ]

        let close = try ServerClose.pane(try layout.pane(31), in: layout)

        XCTAssertEqual(Set(close.ending.map(\.address)), ["t1", "air/t9"])
        XCTAssertEqual(close.refusal?.message, "Closing pane t1 would stop review.")
        XCTAssertThrowsError(try close.check(in: layout, force: false))
        let effects = try await run(close, in: layout, unreachable: ["air/t9"])
        let tab = await effects.document.workspaces.first?.tabs.first
        XCTAssertEqual(tab?.terminals.compactMap(\.terminal), ["t2", "t3"], "the helper's float left with t1")
        let log = await effects.log
        XCTAssertEqual(Array(log.suffix(2)), ["kill air/t9", "kill t1"], "air's refusal ends nothing else")
    }

    func test_aListedTerminalsRefusedKill_failsTheClose() async throws {
        let layout = layout([try pane("t1", 31), try pane("t2", 32)], offline: ["air"])

        do {
            let effects = try await run(
                try ServerClose.pane(try layout.pane(31), in: layout), in: layout, unreachable: ["t1"])
            XCTFail("closed it: \(await effects.log)")
        } catch ServerError.refused(kind: "unavailable", _, _) {}
    }

    func test_anIdleHelperOnAnOfflineMachine_closesWithItsParent_unrefused() throws {
        var layout = layout([try pane("t1", 31), try pane("t2", 32)], offline: ["air"], floats: ["air/t9"])
        layout.offline = [try pane("air/t9", 9, labels: ["zen.parent": "mac-core/t1"])]

        let close = try ServerClose.pane(try layout.pane(31), in: layout)

        XCTAssertEqual(Set(close.ending.map(\.address)), ["t1", "air/t9"])
        XCTAssertNil(close.refusal)
    }

    func test_aListedPaneOnAMachineThatWentOffline_isRefusedInTheGatesWords() throws {
        let layout = layout([try pane("air/t9", 9, labels: ["zen.name": "review"])], offline: ["air"])

        XCTAssertThrowsError(try ServerClose.pane(try layout.pane(.name("review")), in: layout)) { error in
            XCTAssertEqual(error as? ZenFailure, .app("air is not connected, so its workspaces can't change."))
        }
    }

    func test_anOfflineMachinesTerminals_areTheLiveOnesTheSnapshotHoldsThere() throws {
        let snapshot = [
            try pane("t1", 31), try pane("air/t9", 9), try pane("pro/t2", 2),
            try ServerTerminal.fixture(["address": "air/t8", "state": "exited"]),
        ]

        XCTAssertEqual(ServerLayout.offline(in: snapshot, on: ["air"], besides: []).map(\.address), ["air/t9"])
        XCTAssertEqual(
            ServerLayout.offline(in: snapshot, on: ["air"], besides: [try pane("air/t9", 9)]).map(\.address), [],
            "a terminal the list already holds")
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

    func test_theCallersOwnPane_endsLast_afterTheDocumentDropsIt() async throws {
        let layout = layout(try family(), caller: "t1")

        let effects = try await run(try ServerClose.pane(try layout.pane(nil), in: layout), in: layout)

        let log = await effects.log
        XCTAssertEqual(log.first, "write mac")
        XCTAssertEqual(log.last, "kill t1 by t1")
        XCTAssertEqual(log.count, 6, "\(log)")
    }

    func test_aParentClosingItsHelper_endsItAsItsParent_soTheExitIsNoNewsToIt() async throws {
        let layout = layout(try family(), caller: "t1")

        let effects = try await run(try ServerClose.pane(try layout.pane(.name("review")), in: layout), in: layout)

        let kills = await effects.log.filter { $0.hasPrefix("kill") }
        XCTAssertEqual(Set(kills), ["kill t2 by t1", "kill t4 by t1"])
    }

    func test_aCloseTheAppRuns_endsOnlyTheCallersHelper_thatTheAppShows() throws {
        let layout = layout(try family(), caller: "t1")
        let shown = view(showing: ["t1": 31, "t2": 32, "t3": 33, "t4": 34])

        XCTAssertEqual(layout.callersHelper(.name("review"), shownIn: shown), "t2")
        XCTAssertEqual(layout.callersHelper(.token(32), shownIn: shown), "t2")
        XCTAssertNil(layout.callersHelper(.token(34), shownIn: shown), "a helper of the caller's helper")
        XCTAssertNil(layout.callersHelper(.token(33), shownIn: shown))
        XCTAssertNil(self.layout(try family()).callersHelper(.name("review"), shownIn: shown), "no caller")
        XCTAssertNil(layout.callersHelper(.name("review"), shownIn: view(showing: ["t1": 31])), "not shown")
        XCTAssertNil(layout.callersHelper(.name("review"), shownIn: nil), "no view")
    }

    func test_aCloseTheAppRuns_findsTheCallersHelperOnAnotherMachine_byTheAppsToken() throws {
        let terminals = try family() + [try pane("air/t12", 7, labels: ["zen.parent": "mac-core/t1"])]
        let layout = layout(terminals, caller: "t1", connected: ["air"])

        XCTAssertEqual(layout.callersHelper(.token(40), shownIn: view(showing: ["t1": 31, "air/t12": 40])), "air/t12")
        XCTAssertNil(layout.callersHelper(.token(7), shownIn: view(showing: ["air/t12": 40])), "air's own token")
    }

    func test_anAppClose_namesTheCallersHelper_byTheAppsToken() throws {
        let layout = layout(try family(), caller: "t1")
        let shown = view(showing: ["t1": 31, "t2": 32])

        XCTAssertEqual(AppClose.plan(.name("review"), in: layout, shownIn: shown).helper?.token, 32)
        XCTAssertNil(AppClose.plan(.token(31), in: layout, shownIn: shown).helper, "not a helper")
        XCTAssertNil(AppClose.plan(.name("review"), in: nil, shownIn: shown).helper, "no layout")
    }

    func test_anAppClose_killsTheHelperBetweenTheAppsDryRunAndItsClose() async throws {
        let close = AppClose(target: .name("review"), helper: ("t2", 32))
        let log = Log()
        let logged = { (pane: ControlAddress.Pane?, dryRun: Bool) in
            log.add((dryRun ? "dry " : "close ") + String(describing: pane))
        }

        try await close.run(close: logged, kill: { log.add("kill \($0)") }, shows: { _ in true })
        let pane = String(describing: ControlAddress.Pane?.some(.token(32)))
        XCTAssertEqual(log.lines, ["dry \(pane)", "kill t2", "close \(pane)"])

        let refused = Log()
        do {
            try await close.run(
                close: { _, dryRun in if dryRun { throw ZenFailure.app("refused") } },
                kill: { refused.add("kill \($0)") }, shows: { _ in true })
            XCTFail("the app refused")
        } catch {}
        XCTAssertEqual(refused.lines, [], "a refused close ends nothing")

        let gone = { (_: ControlAddress.Pane?, dryRun: Bool) in if !dryRun { throw ZenFailure.app("gone") } }
        try await close.run(close: gone, kill: { _ in }, shows: { _ in false })
        do {
            try await close.run(close: gone, kill: { _ in }, shows: { _ in true })
            XCTFail("a pane the app still shows")
        } catch {}

        let plain = Log()
        try await AppClose(target: .token(31), helper: nil).run(
            close: { pane, dryRun in plain.add("\(dryRun) " + String(describing: pane)) },
            kill: { plain.add("kill \($0)") }, shows: { _ in true })
        XCTAssertEqual(plain.lines, ["false " + String(describing: ControlAddress.Pane?.some(.token(31)))])
    }

    private final class Log {
        private(set) var lines: [String] = []
        func add(_ line: String) { lines.append(line) }
    }

    private func view(showing tokens: KeyValuePairs<String, Int>) -> ViewResult {
        let panes = tokens.map { address, token in
            ListResult.Pane(
                token: token, address: address, drawer: nil, title: "", cwd: "/", busy: false, agent: nil,
                firstTask: nil, tabNamed: false)
        }
        let tab = ViewResult.Tab(key: firstTab, id: "w1.t1", title: "", active: true, panes: panes)
        let space = ViewResult.Workspace(
            key: workspaceKey, title: "app", folder: "/src/app", machine: nil, configured: true, worktree: nil,
            active: true, tabs: [tab])
        return ViewResult(windows: [ViewResult.Window(id: "w1", key: true, workspaces: [space])])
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
        XCTAssertEqual(close.refusal?.message, "Closing pane t4 would stop scratch.")
    }

    func test_aClosedTab_leavesTheDocumentByItsKey_whenItsPaneHasNoLiveTerminal() async throws {
        let layout = layout([])

        let effects = try await run(try ServerClose.tab(secondTab.uuidString, in: layout), in: layout)

        let tabs = await effects.document.workspaces.flatMap(\.tabs).map(\.key)
        XCTAssertEqual(tabs, [firstTab])
    }

    func test_theWindowsLastTabOrWorkspace_isRefused_unlessAnotherDocumentHoldsOne() throws {
        let alone = layout([try pane("t4", 34)])
        let lastTab = ServerLayout(
            terminals: alone.terminals, machines: [],
            documents: [ServerLayout.Held(machine: nil, document: alone.documents[0].document.removingTab(firstTab))],
            caller: nil)

        let tab = try ServerClose.tab(secondTab.uuidString, in: lastTab)
        let pane = try ServerClose.pane(try lastTab.pane(34), in: lastTab)
        let workspace = try ServerClose.workspace("app", in: alone)

        XCTAssertEqual(tab.refusal?.message, "Closing tab \(secondTab.uuidString) would close the window.")
        XCTAssertEqual(pane.refusal?.message, "Closing pane t4 would close the window.")
        XCTAssertEqual(workspace.refusal?.message, "Closing workspace app would close the window.")
        XCTAssertNil(try ServerClose.tab(secondTab.uuidString, in: alone).refusal)
        let other = LayoutDocument.Workspace(
            key: UUID(), folder: "/src/api", configured: false, name: nil, pinnedName: nil, worktree: nil,
            tabs: [LayoutDocument.Tab(key: UUID(), name: nil, panes: leaf("t9", 39), drawers: .init(), floats: [])])
        let twoMachines = ServerLayout(
            terminals: alone.terminals, machines: [],
            documents: alone.documents + [
                ServerLayout.Held(machine: "air", document: LayoutDocument(workspaces: [other]))
            ],
            caller: nil)
        XCTAssertNil(try ServerClose.workspace("app", in: twoMachines).refusal)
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
        let close = try ServerClose.tab(secondTab.uuidString, in: layout)

        do {
            _ = try await run(close, in: layout, stored: ["mac": stored])
            XCTFail("closed a tab that changed")
        } catch let failure as ZenFailure {
            XCTAssertTrue(failure.message.hasPrefix("The layout changed while zen was closing tab"), failure.message)
        }
    }

    func test_aPaneOnAMachineWhoseLayoutCantBeRead_isRefused_beforeAnyKill() async throws {
        var layout = layout([try pane("t9", 39)])
        layout.unreadable = [nil: .app("unreadable")]
        let close = try ServerClose.pane(try layout.pane(39), in: layout)

        do {
            let effects = try await run(close, in: layout)
            XCTFail("closed it: \(await effects.log)")
        } catch let failure as ZenFailure {
            XCTAssertEqual(failure, .app("unreadable"))
        }
    }

    func test_aDocumentAnotherStoreWrote_namesNoTerminalTheCloseEnds() throws {
        let terminals = [try pane("t4", 34)]
        let fresh = layout(terminals)
        let copied = LayoutDocument(workspaces: fresh.documents[0].document.workspaces, core: "old-core")
        let layout = ServerLayout(
            terminals: terminals, machines: [],
            documents: [ServerLayout.held(copied, on: nil, ids: LayoutDocument.ServerIDs(core: "mac-core"))],
            caller: nil, core: "mac-core")

        XCTAssertEqual(try ServerClose.tab(secondTab.uuidString, in: layout).ending.map(\.address), [])
        XCTAssertEqual(try ServerClose.tab(secondTab.uuidString, in: fresh).ending.map(\.address), ["t4"])
    }

    func test_aHelperAloneInItsTab_emptiesIt_soItsFloatEnds_andTheWindowsLastTabsCount() throws {
        let terminals = [
            try pane("t1", 31), try pane("t2", 32), try pane("t3", 33),
            try pane("t4", 34, labels: ["zen.parent": "t1"]),
            try ServerTerminal.fixture([
                "address": "t7", "title": "", "labels": ["zen.tool": "scratch", "zen.tab": secondTab.uuidString],
                "foreground": ["pid": 52, "name": "zsh", "argv": [], "cwd": "/", "shell": true],
            ]),
        ]
        let layout = layout(terminals)

        let pane = try ServerClose.pane(try layout.pane(31), in: layout)
        let tab = try ServerClose.tab(firstTab.uuidString, in: layout)

        XCTAssertEqual(Set(pane.ending.map(\.address)), ["t1", "t4", "t7"])
        XCTAssertNil(pane.refusal)
        XCTAssertEqual(tab.refusal?.message, "Closing tab \(firstTab.uuidString) would close the window.")
    }

    func test_aCloseAcrossMachines_writesTheClosedTabsDocumentLast() async throws {
        let air = LayoutDocument.Workspace(
            key: UUID(), folder: "/srv", configured: false, name: nil, pinnedName: nil, worktree: nil,
            tabs: [
                LayoutDocument.Tab(
                    key: UUID(), name: nil,
                    panes: .split(axis: .vertical, ratio: 0.5, a: leaf("air/t8", 38), b: leaf("air/t9", 39)),
                    drawers: .init(), floats: [])
            ])
        let base = layout(
            [try pane("t4", 34), try pane("air/t9", 39, labels: ["zen.parent": "mac-core/t4"])], connected: ["air"])
        let layout = ServerLayout(
            terminals: base.terminals, machines: base.machines,
            documents: base.documents + [
                ServerLayout.Held(machine: "air", document: LayoutDocument(workspaces: [air]))
            ],
            caller: nil, core: "mac-core")

        let effects = try await run(try ServerClose.tab(secondTab.uuidString, in: layout), in: layout)

        let log = await effects.log
        XCTAssertEqual(Array(log.prefix(2)), ["write air", "write mac"])
    }

    func test_aClosedTabLeavesTheDocument_soAnAppAttachingLaterDoesNotStartItAgain() throws {
        let layout = layout(try family())
        let close = try ServerClose.tab(firstTab.uuidString, in: layout)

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

    func test_aCloseFindsByNameOnlyTheCallersHelper_andByAddressAnyPane() throws {
        let layout = layout(
            [
                try pane("t1", 31), try pane("t2", 32, labels: ["zen.name": "tests", "zen.parent": "t1"]),
                try pane("t8", 38, labels: ["zen.name": "review", "zen.parent": "t6"]),
            ], caller: "t1")

        XCTAssertEqual(try layout.pane(.name("tests"), onlyCallers: true).address, "t2")
        XCTAssertEqual(try layout.pane(.name("t8"), onlyCallers: true).address, "t8")
        XCTAssertThrowsError(try layout.pane(.name("review"), onlyCallers: true)) { error in
            XCTAssertEqual(
                error as? ZenFailure,
                .app("You started no pane named review. Pane t8 has that name. Name it by its address. (refused)"))
        }
    }

}
