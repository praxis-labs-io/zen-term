import LayoutKit
import ServerKit
import WorktreeKit
import XCTest

@testable import ZenTerm

final class LayoutDocumentTests: XCTestCase {
    private func terminal(_ cwd: String, _ address: String? = nil) -> LayoutDocument.Terminal {
        LayoutDocument.Terminal(cwd: cwd, terminal: address)
    }

    private func document() -> LayoutDocument {
        let split = LayoutDocument.Pane.split(
            axis: .vertical, ratio: 0.4, a: .leaf(terminal("/repo", "t1")),
            b: .split(axis: .horizontal, ratio: 0.5, a: .leaf(terminal("/repo/a")), b: .leaf(terminal("/repo/b", "t3")))
        )
        let tab = LayoutDocument.Tab(
            key: UUID(), name: "Build", panes: split,
            drawers: LayoutDocument.Drawers(bottom: terminal("/repo", "t4"), right: nil),
            floats: [
                LayoutDocument.Float(
                    pane: LayoutDocument.Terminal(
                        cwd: "/repo", terminal: "t5",
                        record: PaneRecord(name: "tests", parent: 3, outlivesParent: true, labelsPending: true)))
            ])
        let worktree = LayoutDocument.Workspace(
            key: UUID(), folder: "/repo-wt", configured: true, name: "Repo", pinnedName: nil,
            worktree: LayoutDocument.Worktree(parentTitle: "Repo", parentFolder: "/repo", name: "wt"),
            tabs: [
                tab,
                LayoutDocument.Tab(
                    key: UUID(), name: nil, panes: .leaf(terminal("/repo-wt")), drawers: .init(bottom: nil, right: nil),
                    floats: []),
            ])
        let unconfigured = LayoutDocument.Workspace(
            key: UUID(), folder: "/Users/me", configured: false, name: nil, pinnedName: "Scratch",
            worktree: nil,
            tabs: [
                LayoutDocument.Tab(
                    key: UUID(), name: nil, panes: .leaf(terminal("/tmp")), drawers: .init(bottom: nil, right: nil),
                    floats: [])
            ])
        return LayoutDocument(workspaces: [worktree, unconfigured])
    }

    private func json(_ text: String) -> Data { Data(text.utf8) }

    func test_aDocumentRoundTrips() throws {
        let original = document()

        let decoded = try LayoutDocument.decode(original.encoded())

        XCTAssertEqual(decoded, original)
        XCTAssertEqual(LayoutDocument.read(try original.encoded()), .document(original))
    }

    func test_aGivenNameIsOneLine_andNothingLeftClearsIt() throws {
        let original = document()
        let workspace = original.workspaces[0]

        XCTAssertEqual(
            original.renamingTab(workspace.tabs[0].key, to: "\nApi\r\nserver\n")?.workspaces[0].tabs[0].name,
            "Api server")
        XCTAssertEqual(
            original.renamingWorkspace(workspace.key, to: "Api\u{2028}server")?.workspaces[0].pinnedName, "Api server")
        XCTAssertNil(LayoutDocument.givenName("\n\u{1B}\u{85}"))
        XCTAssertEqual(LayoutDocument.givenName(" 👩‍💻 نمی‌خواهم "), "👩‍💻 نمی‌خواهم")
    }

    func test_namesAnOlderAppStoredWithLineBreaks_readOnOneLine() throws {
        let key = "7B5B2E0C-8C0E-4C39-9A37-0A4C4B8E7F10"
        let stored = """
            {"schema":2,"workspaces":[{"key":"\(key)","folder":"/a","configured":false,"name":"my\\napp",
            "pinnedName":"your\\napp","tabs":[{"key":"\(key)","name":"one\\ntwo","drawers":{},"floats":[],
            "panes":{"leaf":{"cwd":"/a","record":{"name":"re\\nview","parent":3,"outlivesParent":true}}}}]}]}
            """

        let workspace = try LayoutDocument.decode(json(stored)).workspaces[0]

        XCTAssertEqual(workspace.name, "my app")
        XCTAssertEqual(workspace.pinnedName, "your app")
        XCTAssertEqual(workspace.tabs[0].name, "one two")
        XCTAssertEqual(
            workspace.tabs[0].terminals.map(\.record),
            [LayoutDocument.Record(name: "re view", parent: 3, outlivesParent: true)])
    }

    func test_aPaneTreeEncodesAsLeafAndSplitObjects() throws {
        let pane = LayoutDocument.Pane.split(
            axis: .vertical, ratio: 0.5, a: .leaf(terminal("/a", "t1")), b: .leaf(terminal("/b")))

        let encoded = try JSONEncoder().encode(pane)

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let split = try XCTUnwrap(object["split"] as? [String: Any])
        XCTAssertEqual(split["axis"] as? String, "vertical")
        XCTAssertEqual(split["ratio"] as? Double, 0.5)
        let a = try XCTUnwrap((split["a"] as? [String: Any])?["leaf"] as? [String: Any])
        XCTAssertEqual(a["cwd"] as? String, "/a")
        XCTAssertEqual(a["terminal"] as? String, "t1")
    }

    func test_aNewerSchemaReadsAsNewer_andAMissingOrOlderOneAsUnreadable() throws {
        func withSchema(_ schema: Int) throws -> Data {
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: document().encoded()) as? [String: Any])
            object["schema"] = schema
            return try JSONSerialization.data(withJSONObject: object)
        }
        let newer = try withSchema(LayoutDocument.currentSchema + 1)

        XCTAssertThrowsError(try LayoutDocument.decode(newer)) {
            XCTAssertEqual($0 as? LayoutDocument.Unreadable, .newer(LayoutDocument.currentSchema + 1))
        }
        XCTAssertEqual(LayoutDocument.read(newer), .newer(schema: LayoutDocument.currentSchema + 1))
        XCTAssertThrowsError(try LayoutDocument.decode(json(#"{"workspaces":[]}"#))) {
            XCTAssertEqual($0 as? LayoutDocument.Unreadable, .schema(nil))
        }
        XCTAssertEqual(LayoutDocument.read(try withSchema(0)), .unreadable)
    }

    func test_aPanesTokenIsNeverStored() throws {
        var terminal = terminal("/a", "t1")
        terminal.pane = 7

        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(terminal)) as? [String: Any])

        XCTAssertEqual(Set(object.keys), ["cwd", "terminal"])
    }

    func test_aSchemaOneDocumentMigrates_droppingHostWorkspaces_andKeyingEveryTab() throws {
        let local = UUID()
        let keyed = UUID()
        let schemaOne = json(
            """
            {"schema":1,"core":"c1","workspaces":[
              {"key":"\(UUID().uuidString)","folder":"/Users/me","host":"box","configured":false,
               "tabs":[{"panes":{"leaf":{"cwd":"/"}},"drawers":{},"floats":[]}]},
              {"key":"\(local.uuidString)","folder":"/repo","configured":true,"name":"Repo",
               "tabs":[
                 {"key":"\(keyed.uuidString)","name":"Build","panes":{"split":{"axis":"vertical","ratio":0.4,
                   "a":{"leaf":{"cwd":"/repo","terminal":"t1","pane":4,"record":{"name":"tests","parent":3,
                     "outlivesParent":false}}},
                   "b":{"leaf":{"cwd":"/repo/b","terminal":"t2","pane":5}}}},
                  "drawers":{"bottom":{"cwd":"/repo","terminal":"t3","pane":6}},"floats":[]},
                 {"panes":{"leaf":{"cwd":"/repo","terminal":"t4"}},"drawers":{},"floats":[]}]}]}
            """)

        let migrated = try LayoutDocument.decode(schemaOne)

        XCTAssertEqual(migrated.schema, LayoutDocument.pagelessSchema)
        XCTAssertEqual(migrated.core, "c1")
        XCTAssertEqual(migrated.workspaces.map(\.key), [local], "an SSH host workspace survived")
        let tabs = try XCTUnwrap(migrated.workspaces.first?.tabs)
        guard tabs.count == 2 else { return XCTFail("the migrated workspace has \(tabs.count) tabs") }
        XCTAssertEqual(tabs.first?.key, keyed, "a tab lost the key it had")
        XCTAssertEqual(tabs.map(\.name), ["Build", nil])
        XCTAssertNotEqual(tabs[1].key, keyed)
        XCTAssertEqual(
            tabs[0].terminals,
            [
                LayoutDocument.Terminal(
                    cwd: "/repo", terminal: "t1", record: PaneRecord(name: "tests", parent: 3, labelsPending: true)),
                LayoutDocument.Terminal(cwd: "/repo/b", terminal: "t2"),
                LayoutDocument.Terminal(cwd: "/repo", terminal: "t3"),
            ])
        XCTAssertEqual(try LayoutDocument.decode(migrated.encoded()), migrated, "the migration is not stable")
    }

    func test_aRecordInASchemaTwoLayout_staysInTheDocumentUntilItsTerminalCarriesTheLabels() throws {
        let schemaTwo = json(
            """
            {"schema":2,"core":"c1","workspaces":[{"key":"\(UUID().uuidString)","folder":"/repo","configured":true,
              "name":"Repo","tabs":[{"key":"\(UUID().uuidString)","name":null,
                "panes":{"leaf":{"cwd":"/repo","terminal":"t1"}},"drawers":{},
                "floats":[{"pane":{"cwd":"/repo","terminal":"t2",
                  "record":{"name":"review","parent":1,"outlivesParent":true}}}]}]}]}
            """)
        let float = try XCTUnwrap(LayoutDocument.decode(schemaTwo).workspaces.first?.tabs.first?.floats.first?.pane)
        var record = PaneRecord()

        try XCTUnwrap(float.record).apply(to: &record)

        XCTAssertEqual(
            record, PaneRecord(name: "review", parent: 1, outlivesParent: true, labelsPending: true),
            "a helper restored from the layout lost its name or parent")
        let written = LayoutDocument.Terminal(cwd: "/repo", terminal: "t2", record: record)
        XCTAssertEqual(written.record, float.record, "a write dropped the record before its terminal had the labels")
        XCTAssertEqual(record.load([ServerLabel.pane: "8"]), record.serverLabels)
        XCTAssertNotNil(
            LayoutDocument.Terminal(cwd: "/repo", terminal: "t2", record: record).record,
            "a label of another kind counted")
        XCTAssertEqual(record.load(record.serverLabels), [:])
        XCTAssertFalse(record.labelsPending)
        XCTAssertNil(
            LayoutDocument.Terminal(cwd: "/repo", terminal: "t2", record: record).record,
            "a labeled terminal's record stayed")
    }

    func test_aPageStoresItsURLTokenAndSessionState_andOlderLeavesAndPagesDecodeWithout() throws {
        let page = LayoutDocument.Terminal(
            cwd: "/repo", record: PaneRecord(name: "spec", parent: 4),
            page: LayoutDocument.Page(url: "http://localhost:3000/a", token: 12, sessionState: Data([0, 1, 255])))
        let pane = LayoutDocument.Pane.split(
            axis: .vertical, ratio: 0.6, a: .leaf(terminal("/repo", "t1")), b: .leaf(page))

        XCTAssertEqual(try JSONDecoder().decode(LayoutDocument.Pane.self, from: JSONEncoder().encode(pane)), pane)

        let older = try JSONDecoder().decode(
            LayoutDocument.Terminal.self,
            from: json(#"{"cwd":"/repo","record":{"name":"spec","outlivesParent":false}}"#))
        XCTAssertNil(older.page)
        let stateless = try JSONDecoder().decode(
            LayoutDocument.Page.self, from: json(#"{"url":"http://localhost:3000/a","token":12}"#))
        XCTAssertNil(stateless.sessionState)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(older)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["cwd", "record"])
    }

    func test_agentPageOwnershipSurvivesLayoutRoundTrip() throws {
        let page = LayoutDocument.Terminal(
            cwd: "/repo", record: PaneRecord(parent: 14),
            page: LayoutDocument.Page(url: "https://example.com", token: 18, agentID: "server/t9"))
        let tab = LayoutDocument.Tab(
            key: UUID(), name: nil, panes: .leaf(page), drawers: .init(right: page), floats: [])
        let workspace = LayoutDocument.Workspace(
            key: UUID(), folder: "/repo", configured: false, name: nil, pinnedName: nil, worktree: nil,
            tabs: [tab])
        let data = try LayoutDocument(workspaces: [workspace]).encoded()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let restored = try LayoutDocument.decode(data).workspaces[0].tabs[0]

        XCTAssertEqual(object["schema"] as? Int, 4)

        XCTAssertEqual(restored.panes.terminals.first?.page?.agentID, "server/t9")
        XCTAssertEqual(restored.panes.terminals.first?.record?.parent, 14)
        XCTAssertEqual(restored.drawers.right?.page?.agentID, "server/t9")
        XCTAssertEqual(restored.drawers.right?.record?.parent, 14)

        let legacy = try JSONDecoder().decode(
            LayoutDocument.Page.self, from: json(#"{"url":"https://example.com","token":18}"#))
        XCTAssertNil(legacy.agentID)
    }

    func test_aPagesParentAddressRoundTrips_withoutItsToken_andLeavesTheSchemaAnOlderAppReads() throws {
        func document(_ record: PaneRecord) -> LayoutDocument {
            let page = LayoutDocument.Terminal(
                cwd: "/repo", record: record, page: LayoutDocument.Page(url: "https://example.com", token: 18))
            let tab = LayoutDocument.Tab(key: UUID(), name: nil, panes: .leaf(page), drawers: .init(), floats: [])
            return LayoutDocument(workspaces: [
                LayoutDocument.Workspace(
                    key: UUID(), folder: "/repo", configured: false, name: nil, pinnedName: nil, worktree: nil,
                    tabs: [tab])
            ])
        }
        func stored(_ record: PaneRecord) throws -> LayoutDocument.Terminal {
            let decoded = try LayoutDocument.decode(try document(record).encoded())
            return try XCTUnwrap(decoded.workspaces.first?.tabs.first?.terminals.first)
        }

        let addressed = PaneRecord(name: "spec", parent: 14, parentAddress: "id-air/t9")
        XCTAssertEqual(try stored(addressed).page?.parent, "id-air/t9")
        XCTAssertNil(try stored(addressed).record?.parent, "an older app closes a page on a token it cannot find")
        XCTAssertEqual(document(addressed).schema, document(PaneRecord(parent: 14)).schema)

        let unnamed = try stored(PaneRecord(parent: 14, parentAddress: "id-air/t9", outlivesParent: true)).pageRecord()
        XCTAssertEqual(unnamed.parentAddress, "id-air/t9")
        XCTAssertTrue(unnamed.outlivesParent, "a page with no name lost that it outlives its parent")

        let tokenOnly = try stored(PaneRecord(name: "spec", parent: 14))
        XCTAssertNil(tokenOnly.page?.parent)
        XCTAssertEqual(tokenOnly.record?.parent, 14)
    }

    func test_anAgentsNavigationRoundTrips_andLeavesTheSchemaAnOlderAppReads() throws {
        let url = try XCTUnwrap(URL(string: "http://localhost:3000/b"))
        let navigation = LayoutDocument.AgentNavigation(id: UUID(), url: url)
        func document(_ navigation: LayoutDocument.AgentNavigation?) -> LayoutDocument {
            let page = LayoutDocument.Page(
                url: "http://localhost:3000/a", token: 12, agentID: "server/t9", agentNavigation: navigation)
            let tab = LayoutDocument.Tab(
                key: UUID(), name: nil, panes: .leaf(.init(cwd: nil, page: page)), drawers: .init(), floats: [])
            return LayoutDocument(workspaces: [
                .init(
                    key: UUID(), folder: "/repo", configured: false, name: nil, pinnedName: nil, worktree: nil,
                    tabs: [tab])
            ])
        }
        let written = document(navigation)

        XCTAssertEqual(try LayoutDocument.decode(written.encoded()), written)
        XCTAssertEqual(written.schema, document(nil).schema)
        XCTAssertNil(
            try JSONDecoder().decode(
                LayoutDocument.Page.self, from: json(#"{"url":"https://example.com","token":18}"#)
            ).agentNavigation)
    }

    func test_aDrawersPageKeepsItsSessionState_acrossADocumentWrittenWithoutThem() {
        let page = LayoutDocument.Terminal(
            cwd: "/repo",
            page: LayoutDocument.Page(url: "http://localhost:3000/a", token: 12, sessionState: Data([1])))
        let workspace = LayoutDocument.Workspace(
            key: UUID(), folder: "/repo", configured: false, name: nil, pinnedName: nil, worktree: nil,
            tabs: [
                LayoutDocument.Tab(
                    key: UUID(), name: nil, panes: .leaf(terminal("/repo", "t1")), drawers: .init(right: page),
                    floats: [])
            ])
        let stored = LayoutDocument(workspaces: [workspace])

        XCTAssertNil(stored.withoutPageSessionStates.workspaces[0].tabs[0].drawers.right?.page?.sessionState)
        XCTAssertEqual(stored.withoutPageSessionStates.takingPageSessionStates(from: stored), stored)
    }

    func test_aDocumentHoldingAPage_isWrittenInASchemaAnAppBeforePagesRefuses_andOneWithoutStaysReadable() throws {
        func written(_ document: LayoutDocument) throws -> Int? {
            let object = try JSONSerialization.jsonObject(with: document.encoded()) as? [String: Any]
            return object?["schema"] as? Int
        }
        let page = LayoutDocument.Terminal(
            cwd: "/repo", page: LayoutDocument.Page(url: "http://localhost:3000/a", token: 12))
        func holding(_ edit: (inout LayoutDocument.Tab) -> Void) -> LayoutDocument {
            var tab = LayoutDocument.Tab(
                key: UUID(), name: nil, panes: .leaf(terminal("/repo", "t1")), drawers: .init(), floats: [])
            edit(&tab)
            return LayoutDocument(workspaces: [
                LayoutDocument.Workspace(
                    key: UUID(), folder: "/repo", configured: true, name: nil, pinnedName: nil, worktree: nil,
                    tabs: [tab])
            ])
        }
        let holdingPages = [
            holding { $0.panes = .split(axis: .vertical, ratio: 0.5, a: $0.panes, b: .leaf(page)) },
            holding { $0.drawers.right = page },
            holding { $0.floats = [LayoutDocument.Float(pane: page)] },
        ]

        for document in holdingPages {
            let schema = try XCTUnwrap(written(document))
            XCTAssertEqual(schema, 3)
            XCTAssertEqual(try LayoutDocument.decode(document.encoded()), document)
        }
        XCTAssertEqual(
            try written(document()), LayoutDocument.pagelessSchema, "a document with no page shut out older apps")
    }

    func test_onlyAPageInScratchRaisesTheSchema_andBothKindsRoundTrip() throws {
        func document(scratch: LayoutDocument.Terminal?) -> LayoutDocument {
            LayoutDocument(workspaces: [
                LayoutDocument.Workspace(
                    key: UUID(), folder: "/repo", configured: true, name: nil, pinnedName: nil, worktree: nil,
                    tabs: [
                        LayoutDocument.Tab(
                            key: UUID(), name: nil, panes: .leaf(terminal("/repo", "t1")), drawers: .init(),
                            scratch: scratch, floats: [])
                    ])
            ])
        }
        let shell = document(scratch: terminal("/repo", "t2"))
        let page = document(
            scratch: LayoutDocument.Terminal(
                cwd: "/repo", page: LayoutDocument.Page(url: "http://localhost:3000/a", token: 12)))

        XCTAssertEqual(shell.schema, 2, "a shell in Scratch shut out older apps")
        XCTAssertEqual(page.schema, 5, "an older app would drop the page on its next write")
        for written in [shell, page] {
            XCTAssertEqual(try LayoutDocument.decode(written.encoded()), written)
        }
        XCTAssertEqual(shell.workspaces[0].tabs[0].terminals.map(\.terminal), ["t1", "t2"])
        XCTAssertNil(shell.removingTerminals(["t2"]).workspaces[0].tabs[0].scratch)
        XCTAssertEqual(
            shell.stored(on: nil, core: nil, ids: .init(core: "c1")).seen(from: "air", ids: .init(core: "c2"))
                .workspaces[0].tabs[0].scratch?.terminal, "air/t2")
    }

    func test_anotherAppsUnnamedPane_waitsUntilThatAppNamesItsTerminal() {
        func tab(_ key: UUID, _ panes: LayoutDocument.Pane) -> LayoutDocument.Tab {
            LayoutDocument.Tab(key: key, name: nil, panes: panes, drawers: .init(bottom: nil, right: nil), floats: [])
        }
        func workspace(_ key: UUID, _ tabs: [LayoutDocument.Tab]) -> LayoutDocument.Workspace {
            LayoutDocument.Workspace(
                key: key, folder: "/repo", configured: false, name: nil, pinnedName: nil, worktree: nil, tabs: tabs)
        }
        let (shownKey, tabKey, newTabKey, newKey, newWorkspaceTabKey) = (UUID(), UUID(), UUID(), UUID(), UUID())
        let shownPanes = LayoutDocument.Pane.split(
            axis: .vertical, ratio: 0.5, a: .leaf(terminal("/repo", "xps/t23")), b: .leaf(terminal("/repo")))
        let shown = workspace(shownKey, [tab(tabKey, shownPanes)])
        let split = LayoutDocument.Pane.split(axis: .horizontal, ratio: 0.5, a: shownPanes, b: .leaf(terminal("/repo")))
        func incoming(naming address: String?) -> LayoutDocument {
            LayoutDocument(
                workspaces: [
                    workspace(shownKey, [tab(tabKey, split), tab(newTabKey, .leaf(terminal("/repo")))]),
                    workspace(newKey, [tab(newWorkspaceTabKey, .leaf(terminal("/repo", address)))]),
                ], core: "xps")
        }

        XCTAssertEqual(
            incoming(naming: nil).withholdingUnnamed(shownIn: LayoutDocument(workspaces: [shown])),
            LayoutDocument(workspaces: [shown], core: "xps"),
            "another app's split, tab or workspace started a shell here before that app named its terminal")
        let named = incoming(naming: "xps/t24").withholdingUnnamed(shownIn: LayoutDocument(workspaces: [shown]))
        XCTAssertEqual(named.workspaces.map(\.key), [shownKey, newKey])
        XCTAssertEqual(named.workspaces[1].tabs[0].terminals.map(\.terminal), ["xps/t24"])
    }

    func test_aPaneWithNoServerTerminal_keepsItsRecord() {
        let record = PaneRecord(name: "review", parent: 1)

        XCTAssertEqual(
            LayoutDocument.Terminal(cwd: "/repo", record: record).record?.name, "review",
            "a pane running directly lost its name and parent")
        XCTAssertNil(LayoutDocument.Terminal(cwd: "/repo", terminal: "t2", record: record).record)
    }

    func test_aRecordThisAppWrites_isTheSchemaTwoRecordAnOlderAppReads() throws {
        let float = LayoutDocument.Terminal(
            cwd: "/repo", terminal: "t2",
            record: PaneRecord(name: "review", parent: 1, outlivesParent: true, labelsPending: true))
        let document = LayoutDocument(workspaces: [
            LayoutDocument.Workspace(
                key: UUID(), folder: "/repo", configured: true, name: "Repo", pinnedName: nil, worktree: nil,
                tabs: [
                    LayoutDocument.Tab(
                        key: UUID(), name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: "/repo", terminal: "t1")),
                        drawers: .init(bottom: nil, right: nil), floats: [LayoutDocument.Float(pane: float)])
                ])
        ])

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: document.encoded()) as? [String: Any])

        XCTAssertEqual(object["schema"] as? Int, 2, "an older app reads this document as newer and never writes it")
        let workspace = try XCTUnwrap((object["workspaces"] as? [[String: Any]])?.first)
        let tab = try XCTUnwrap((workspace["tabs"] as? [[String: Any]])?.first)
        let pane = try XCTUnwrap((tab["floats"] as? [[String: Any]])?.first?["pane"] as? [String: Any])
        let record = try XCTUnwrap(pane["record"] as? [String: Any])
        XCTAssertEqual(record as NSDictionary, ["name": "review", "parent": 1, "outlivesParent": true])
    }

    func test_aPanesLabelsCarryItsNameParentAndOutliveParent_andLoadBackWhole() {
        let record = PaneRecord(name: "review", parent: 7, outlivesParent: true)
        var loaded = PaneRecord(name: "stale", parent: 2, labelsPending: true)

        _ = loaded.load(record.serverLabels.merging([ServerLabel.pane: "9"]) { $1 })

        XCTAssertEqual(
            record.serverLabels,
            [ServerLabel.name: "review", ServerLabel.parent: "7", ServerLabel.outlivesParent: "true"])
        XCTAssertEqual(loaded, record)
        _ = loaded.load([ServerLabel.parent: "3"])
        XCTAssertEqual(loaded, PaneRecord(parent: 3), "a label left out kept the old value")
        XCTAssertEqual(PaneRecord().serverLabels, [:])
    }

    func test_aDamagedDocumentDecodesToNothing() throws {
        let damaged = [
            json("{\"schema\":1,\"workspaces\":["),
            json("[1,2]"),
            json(#"{"schema":"one","workspaces":[]}"#),
            json(#"{"schema":1,"workspaces":[{"key":"nope"}]}"#),
            json(#"{"schema":1}"#),
        ]
        for data in damaged {
            XCTAssertThrowsError(try LayoutDocument.decode(data), String(decoding: data, as: UTF8.self)) {
                guard case .damaged = $0 as? LayoutDocument.Unreadable else {
                    return XCTFail("\(String(decoding: data, as: UTF8.self)) threw \($0)")
                }
            }
            XCTAssertEqual(LayoutDocument.read(data), .unreadable)
        }
    }

    func test_aWorkspaceWithNoTabsIsDamaged() throws {
        let empty = LayoutDocument.Workspace(
            key: UUID(), folder: "/a", configured: false, name: nil, pinnedName: nil, worktree: nil,
            tabs: [])

        XCTAssertEqual(LayoutDocument.read(try LayoutDocument(workspaces: [empty]).encoded()), .unreadable)
    }

    func test_aSplitRatioOutsideTheRangeIsDamaged() throws {
        let tab = LayoutDocument.Tab(
            key: UUID(), name: nil,
            panes: .split(axis: .vertical, ratio: 1.5, a: .leaf(terminal("/a")), b: .leaf(terminal("/b"))),
            drawers: .init(bottom: nil, right: nil), floats: [])
        let workspace = LayoutDocument.Workspace(
            key: UUID(), folder: "/a", configured: false, name: nil, pinnedName: nil, worktree: nil,
            tabs: [tab])

        XCTAssertEqual(LayoutDocument.read(try LayoutDocument(workspaces: [workspace]).encoded()), .unreadable)
    }

    func test_twoWorkspacesSharingAKeyAreDamaged() throws {
        let workspace = document().workspaces[0]

        XCTAssertEqual(
            LayoutDocument.read(try LayoutDocument(workspaces: [workspace, workspace]).encoded()), .unreadable)
    }

    private func airDocument(_ addresses: [String]) -> LayoutDocument {
        let tab = LayoutDocument.Tab(
            key: UUID(), name: nil, panes: .leaf(terminal("/air", addresses[0])),
            drawers: .init(bottom: nil, right: nil),
            floats: addresses.dropFirst().map { LayoutDocument.Float(pane: terminal("/air", $0)) })
        return LayoutDocument(
            workspaces: [
                LayoutDocument.Workspace(
                    key: UUID(), folder: "/air", configured: false, name: nil, pinnedName: nil, worktree: nil,
                    tabs: [tab])
            ],
            core: "air-core")
    }

    private func addresses(_ document: LayoutDocument) -> [String?] {
        document.workspaces.flatMap { $0.tabs.flatMap(\.terminals) }.map(\.terminal)
    }

    func test_aFloatOnAnotherMachine_isStoredByItsServerID_andEachMacSeesItByItsOwnName() {
        let onAir = LayoutDocument.ServerIDs(core: "air-core", byName: ["work": "work-core"])
        let onWork = LayoutDocument.ServerIDs(core: "work-core", byName: ["air": "air-core"])
        let stored = airDocument(["t1", "work-core/t17"])

        let seenOnAir = stored.seen(from: nil, ids: onAir)
        let seenOnWork = stored.seen(from: "air", ids: onWork)

        XCTAssertEqual(addresses(seenOnAir), ["t1", "work/t17"])
        XCTAssertEqual(addresses(seenOnWork), ["air/t1", "t17"])
        XCTAssertEqual(addresses(seenOnAir.stored(on: nil, core: "air-core", ids: onAir)), ["t1", "work-core/t17"])
        XCTAssertEqual(addresses(seenOnWork.stored(on: "air", core: "air-core", ids: onWork)), ["t1", "work-core/t17"])
    }

    func test_aServerIDThisMacDoesNotKnow_isKeptAsItIs_soWritingTheDocumentBackNeverErasesIt() {
        let ids = LayoutDocument.ServerIDs(core: "work-core", byName: ["air": "air-core"])
        let stored = airDocument(["t1", "pi-core/t4"])

        let seen = stored.seen(from: "air", ids: ids)

        XCTAssertEqual(addresses(seen), ["air/t1", "pi-core/t4"])
        XCTAssertEqual(addresses(seen.stored(on: "air", core: "air-core", ids: ids)), ["t1", "pi-core/t4"])
    }

    func test_thisMacsOwnTerminal_goesIntoAnotherMachinesDocumentWithNoAddress_whileItsServerIDIsUnknown() {
        let ids = LayoutDocument.ServerIDs(core: nil, byName: ["air": "air-core"])

        XCTAssertEqual(addresses(airDocument(["air/t1", "t17"]).stored(on: "air", core: nil, ids: ids)), ["t1", nil])
    }
}
