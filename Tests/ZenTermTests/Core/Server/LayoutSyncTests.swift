import Foundation
import LayoutKit
import TerminalKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked)
@MainActor
struct LayoutSyncTests {
    private final class Server {
        var documents: [String?: (json: Data?, version: UInt64)] = [:]
        var reads: [String?] = []
        var writes: [String?] = []
        var copies: [String: (json: Data, version: UInt64)] = [:]
        var down: Set<String> = []
        var readGate: AsyncStream<Void>?
        var failingReads = 0
        var afterWrite: (() -> Void)?

        func stored(_ machine: String?) -> LayoutDocument? {
            documents[machine]?.json.flatMap { try? LayoutDocument.decode($0) }
        }

        func store(_ document: LayoutDocument, on machine: String?) throws {
            documents[machine] = (try document.encoded(), (documents[machine]?.version ?? 0) + 1)
        }

        var documentsAPI: LayoutSync.Documents {
            LayoutSync.Documents(
                read: { machine in
                    self.reads.append(machine)
                    if let gate = self.readGate { for await _ in gate { break } }
                    if self.failingReads > 0 {
                        self.failingReads -= 1
                        throw CancellationError()
                    }
                    let stored = self.documents[machine]
                    return StoredDocument(json: stored?.json, version: stored?.version ?? 0)
                },
                write: { machine, json, version in
                    self.writes.append(machine)
                    if let machine, self.down.contains(machine) { throw CancellationError() }
                    guard version == self.documents[machine]?.version ?? 0 else {
                        throw DocumentConflict(name: LayoutDocument.name, machine: machine)
                    }
                    self.documents[machine] = (json, version + 1)
                    if let afterWrite = self.afterWrite {
                        afterWrite()
                        for _ in 0..<10 { await Task.yield() }
                    }
                    return version + 1
                })
        }
    }

    private let server = Server()
    private let clock = ManualClock()

    private static func workspace(_ folder: String, terminal: String? = nil) -> LayoutDocument.Workspace {
        LayoutDocument.Workspace(
            key: UUID(), folder: folder, configured: false, name: nil, pinnedName: nil, worktree: nil,
            tabs: [
                LayoutDocument.Tab(
                    key: UUID(), name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: folder, terminal: terminal)),
                    drawers: LayoutDocument.Drawers(), floats: [], recipe: nil)
            ])
    }

    private func copy(of machine: String) throws -> LayoutCopies.Copy {
        let stored = try #require(server.documents["id-\(machine)"])
        return LayoutCopies.Copy(
            machineID: "id-\(machine)", machine: machine, version: stored.version, json: try #require(stored.json))
    }

    private func sync(
        _ launch: LayoutSync.Launch, capture: @escaping (String?) -> LayoutDocument,
        apply: @escaping (String?, LayoutDocument) async -> () -> Void = { _, _ in {} }
    ) -> LayoutSync {
        LayoutSync(
            documents: server.documentsAPI, restored: launch.restored, clock: clock, capture: capture, apply: apply,
            keepCopy: { self.server.copies[$0.machineID] = ($0.json, $0.version) })
    }

    // The app's workspaces per machine, which an applied document replaces as the app's own change would.
    private final class Shown {
        var workspaces: [String?: [LayoutDocument.Workspace]] = [:]
        weak var sync: LayoutSync?
        var applied: [LayoutDocument] = []
        var readied: [LayoutDocument] = []

        func capture(_ machine: String?) -> LayoutDocument {
            LayoutDocument(workspaces: workspaces[machine] ?? [])
        }

        func apply(_ machine: String?, _ document: LayoutDocument) {
            applied.append(document)
            workspaces[machine] = document.workspaces
            sync?.layoutChanged()
        }
    }

    private static func tabs(_ layout: LayoutDocument?) -> Set<UUID>? {
        layout.map { Set($0.workspaces.flatMap(\.tabs).map(\.key)) }
    }

    private static func tab(_ terminal: String) -> LayoutDocument.Tab {
        LayoutDocument.Tab(
            key: UUID(), name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: "/air", terminal: terminal)),
            drawers: LayoutDocument.Drawers(), floats: [], recipe: nil)
    }

    @Test func aTabAddedOnAnotherMacShowsHere_andApplyingItNeverWritesItBack() async throws {
        var air = Self.workspace("/air", terminal: "t1")
        try server.store(LayoutDocument(workspaces: [air]), on: "id-air")
        let launch = LayoutSync.launch(local: nil, copies: [try copy(of: "air")], machines: nil)
        let shown = Shown()
        shown.workspaces["id-air"] = launch.elsewhere.first?.workspaces
        let sync = sync(
            launch, capture: shown.capture, apply: { machine, document in { shown.apply(machine, document) } })
        shown.sync = sync
        await sync.machinesChanged([TerminalKit.Machine(id: "id-air", name: "air", state: .connected)])?.value
        sync.layoutChanged()
        await settle(sync)
        let writes = server.writes.count

        air.tabs.append(Self.tab("t2"))
        try server.store(LayoutDocument(workspaces: [air]), on: "id-air")
        await sync.documentChanged(DocumentChange(name: LayoutDocument.name, machine: "air", version: 2))?.value
        await settle(sync)

        let tabs = try #require(shown.workspaces["id-air"]?.first?.tabs)
        #expect(tabs.flatMap(\.terminals).map(\.terminal) == ["air/t1", "air/t2"])
        #expect(server.writes.count == writes)
    }

    @Test func anotherWritersDocumentShowing_runsTheShownHook_andThisMacsOwnWriteDoesNot() async throws {
        var air = Self.workspace("/air", terminal: "t1")
        try server.store(LayoutDocument(workspaces: [air]), on: "id-air")
        let launch = LayoutSync.launch(local: nil, copies: [try copy(of: "air")], machines: nil)
        let shown = Shown()
        shown.workspaces["id-air"] = launch.elsewhere.first?.workspaces
        let sync = sync(
            launch, capture: shown.capture, apply: { machine, document in { shown.apply(machine, document) } })
        shown.sync = sync
        var shows = 0
        sync.onShown = { shows += 1 }
        await sync.machinesChanged([TerminalKit.Machine(id: "id-air", name: "air", state: .connected)])?.value
        sync.layoutChanged()
        await settle(sync)
        let before = shows

        air.tabs.append(Self.tab("t2"))
        try server.store(LayoutDocument(workspaces: [air]), on: "id-air")
        await sync.documentChanged(DocumentChange(name: LayoutDocument.name, machine: "air", version: 2))?.value
        await settle(sync)

        #expect(shows == before + 1, "a document that opened a tab ran no adoption pass")
    }

    @Test func aMachinesTabsAreUnknownUntilItsDocumentLoads_andTheFirstLoadRunsTheShownHook() async throws {
        let air = Self.workspace("/air", terminal: "t1")
        try server.store(LayoutDocument(workspaces: [air]), on: "id-air")
        let local = Self.workspace("/mac")
        let sync = sync(LayoutSync.Launch()) { machine in LayoutDocument(workspaces: machine == nil ? [local] : []) }
        var shows = 0
        sync.onShown = { shows += 1 }
        #expect(Self.tabs(sync.currentLayout(of: nil)) == nil, "a document not yet read read as one without the tab")
        #expect(Self.tabs(sync.currentLayout(of: "id-air")) == nil)

        sync.layoutChanged()
        await settle(sync)
        await sync.machinesChanged([TerminalKit.Machine(id: "id-air", name: "air", state: .connected)])?.value

        #expect(Self.tabs(sync.currentLayout(of: nil)) == Set(local.tabs.map(\.key)))
        #expect(Self.tabs(sync.currentLayout(of: "id-air")) == Set(air.tabs.map(\.key)))
        #expect(shows == 2, "a terminal waiting on a tab got no pass once its document loaded")
    }

    @Test func aKeptCopyIsNotLoadedUntilARead_whichRunsTheShownHookEvenWhenItChangesNothing() async throws {
        let air = Self.workspace("/air", terminal: "t1")
        try server.store(LayoutDocument(workspaces: [air]), on: "id-air")
        let mac = Self.workspace("/mac")
        try server.store(LayoutDocument(workspaces: [mac]), on: nil)
        let stored = try #require(server.documents[nil])
        let launch = LayoutSync.launch(
            local: StoredDocument(json: stored.json, version: stored.version), copies: [try copy(of: "air")],
            machines: nil)
        let sync = sync(launch) { _ in LayoutDocument(workspaces: []) }
        var shows = 0
        sync.onShown = { shows += 1 }

        #expect(
            Self.tabs(sync.currentLayout(of: nil)) == Set(mac.tabs.map(\.key)), "the launch's own read did not count")
        #expect(
            Self.tabs(sync.currentLayout(of: "id-air")) == nil, "a copy kept from an earlier session read as current")

        await sync.machinesChanged([TerminalKit.Machine(id: "id-air", name: "air", state: .connected)])?.value

        #expect(Self.tabs(sync.currentLayout(of: "id-air")) == Set(air.tabs.map(\.key)))
        #expect(shows == 1, "a read that left the copy unchanged ran no pass for a terminal waiting on its tab")
    }

    @Test func aMachineWithNoDocument_holdsNoTabsOnceRead_butAnUnreadableOneStaysUnknown() async throws {
        server.documents["id-pro"] = (Data("not json".utf8), 1)
        let sync = sync(LayoutSync.Launch()) { _ in LayoutDocument(workspaces: []) }

        await sync.machinesChanged([
            TerminalKit.Machine(id: "id-air", name: "air", state: .connected),
            TerminalKit.Machine(id: "id-pro", name: "pro", state: .connected),
        ])?.value

        #expect(
            Self.tabs(sync.currentLayout(of: "id-air")) == [],
            "a machine with no document kept a terminal waiting forever")
        #expect(
            Self.tabs(sync.currentLayout(of: "id-pro")) == nil, "a document this Mac cannot read said every tab is gone"
        )
    }

    @Test func anotherWritersChangeArrivingWhileNothingIsUnwrittenShows_evenWithASettleTimerPending() async throws {
        let kept = Self.workspace("/kept")
        let theirs = Self.workspace("/theirs")
        try server.store(LayoutDocument(workspaces: [kept]), on: nil)
        let stored = try #require(server.documents[nil])
        let launch = LayoutSync.launch(
            local: StoredDocument(json: stored.json, version: stored.version), copies: [], machines: nil)
        let shown = Shown()
        shown.workspaces[nil] = [kept]
        let sync = sync(
            launch, capture: shown.capture, apply: { machine, document in { shown.apply(machine, document) } })
        shown.sync = sync
        sync.layoutChanged()
        await settle(sync)
        let writes = server.writes.count

        sync.layoutChanged()
        try server.store(LayoutDocument(workspaces: [kept, theirs]), on: nil)
        let version = try #require(server.documents[nil]?.version)
        await sync.documentChanged(DocumentChange(name: LayoutDocument.name, machine: nil, version: version))?.value
        await settle(sync)

        #expect(shown.workspaces[nil]?.map(\.key) == [kept.key, theirs.key])
        #expect(server.writes.count == writes)
    }

    // A show readied against the Air's version 2 waits on `ready` while the test moves the slot on.
    private func airShowHeldWhileReadying(
        _ moveOn: (LayoutSync) async throws -> Void
    ) async throws -> (shown: Shown, sync: LayoutSync) {
        var air = Self.workspace("/air", terminal: "t1")
        try server.store(LayoutDocument(workspaces: [air]), on: "id-air")
        let launch = LayoutSync.launch(local: nil, copies: [try copy(of: "air")], machines: nil)
        let shown = Shown()
        shown.workspaces["id-air"] = launch.elsewhere.first?.workspaces
        var readying = false
        let (ready, release) = AsyncStream<Void>.makeStream()
        let sync = sync(
            launch, capture: shown.capture,
            apply: { machine, document in
                shown.readied.append(document)
                if !readying {
                    readying = true
                    for await _ in ready { break }
                }
                return { shown.apply(machine, document) }
            })
        shown.sync = sync
        await sync.machinesChanged([TerminalKit.Machine(id: "id-air", name: "air", state: .connected)])?.value
        sync.layoutChanged()
        await settle(sync)

        air.tabs.append(Self.tab("t2"))
        try server.store(LayoutDocument(workspaces: [air]), on: "id-air")
        let first = sync.documentChanged(DocumentChange(name: LayoutDocument.name, machine: "air", version: 2))
        await waitUntil("the show readying") { readying }
        try await moveOn(sync)
        release.yield()
        await first?.value
        await settle(sync)
        return (shown, sync)
    }

    @Test func aShowReadiedForAMachineRemovedAndAddedBackMeanwhileShowsOnlyThroughItsNewSlot_andIsNeverWrittenBack()
        async throws
    {
        var readded: Task<Void, Never>?
        var writes = 0
        let held = try await airShowHeldWhileReadying { sync in
            writes = server.writes.count
            await sync.machinesChanged([])?.value
            readded = sync.machinesChanged([TerminalKit.Machine(id: "id-air", name: "air", state: .connected)])
        }
        await readded?.value
        await settle(held.sync)
        #expect(held.shown.applied.count == 1)
        #expect(server.writes.count == writes, "the Air's change is never written back")
    }

    @Test func aMachineRenamedWhileItsShowReadiesShowsUnderItsNewName() async throws {
        let held = try await airShowHeldWhileReadying { sync in
            _ = sync.machinesChanged([TerminalKit.Machine(id: "id-air", name: "laptop", state: .connected)])
        }
        let terminals = held.shown.readied.map {
            $0.workspaces.flatMap(\.tabs).flatMap(\.terminals).compactMap(\.terminal)
        }
        #expect(terminals.prefix(2) == [["air/t1", "air/t2"], ["laptop/t1", "laptop/t2"]])
    }

    @Test func aShowReadiedBeforeANewerDocumentArrivedNeverReachesTheApp_andTheNewerOneDoes() async throws {
        var newer: [UUID] = []
        var refresh: Task<Void, Never>?
        let held = try await airShowHeldWhileReadying { sync in
            var air = try #require(server.stored("id-air")?.workspaces.first)
            air.tabs.append(Self.tab("t3"))
            newer = air.tabs.map(\.key)
            try server.store(LayoutDocument(workspaces: [air]), on: "id-air")
            refresh = sync.documentChanged(DocumentChange(name: LayoutDocument.name, machine: "air", version: 3))
            await waitUntil("the reread of version 3") { server.copies["id-air"]?.version == 3 }
        }
        await refresh?.value
        #expect(held.shown.applied.map { $0.workspaces.flatMap(\.tabs).map(\.key) } == [newer])
    }

    @Test func aChangeNotYetWrittenSurvivesAnotherWritersChange_andBothShow() async throws {
        let mine = Self.workspace("/mine")
        let theirs = Self.workspace("/theirs")
        let kept = Self.workspace("/kept")
        try server.store(LayoutDocument(workspaces: [kept]), on: nil)
        let stored = try #require(server.documents[nil])
        let launch = LayoutSync.launch(
            local: StoredDocument(json: stored.json, version: stored.version), copies: [], machines: nil)
        let shown = Shown()
        shown.workspaces[nil] = [kept]
        let sync = sync(
            launch, capture: shown.capture, apply: { machine, document in { shown.apply(machine, document) } })
        shown.sync = sync
        sync.layoutChanged()
        await settle(sync)

        shown.workspaces[nil] = [kept, mine]
        sync.layoutChanged()
        try server.store(LayoutDocument(workspaces: [kept, theirs]), on: nil)
        let version = try #require(server.documents[nil]?.version)
        await sync.documentChanged(DocumentChange(name: LayoutDocument.name, machine: nil, version: version))?.value
        #expect(shown.workspaces[nil]?.map(\.key) == [kept.key, mine.key], "this Mac's change is never undone")
        await settle(sync)
        await settle(sync)

        #expect(Set(try #require(shown.workspaces[nil]).map(\.key)) == [kept.key, mine.key, theirs.key])
        #expect(Set(try #require(server.stored(nil)).workspaces.map(\.key)) == [kept.key, mine.key, theirs.key])
    }

    @Test func aMergeOntoAnotherWritersChangeShowsThatChange_andIsWrittenOnce() async throws {
        let mine = Self.workspace("/mine")
        let theirs = Self.workspace("/theirs")
        let kept = Self.workspace("/kept")
        try server.store(LayoutDocument(workspaces: [kept]), on: nil)
        let stored = try #require(server.documents[nil])
        let launch = LayoutSync.launch(
            local: StoredDocument(json: stored.json, version: stored.version), copies: [], machines: nil)
        let shown = Shown()
        shown.workspaces[nil] = [kept]
        let sync = sync(
            launch, capture: shown.capture, apply: { machine, document in { shown.apply(machine, document) } })
        shown.sync = sync
        await settle(sync)
        let writes = server.writes.count

        shown.workspaces[nil] = [kept, mine]
        sync.layoutChanged()
        try server.store(LayoutDocument(workspaces: [kept, theirs]), on: nil)
        await settle(sync)
        await settle(sync)

        #expect(Set(try #require(shown.workspaces[nil]).map(\.key)) == [kept.key, mine.key, theirs.key])
        #expect(Set(try #require(server.stored(nil)).workspaces.map(\.key)) == [kept.key, mine.key, theirs.key])
        #expect(server.writes.count == writes + 2, "one write that conflicted, and the merge")
    }

    @Test(arguments: [false, true])
    func aPendingResizeSurvivesPageDriftOrARoundedReread(pageChanged: Bool) async throws {
        let workspace = Self.workspace("/a", terminal: "t1")
        let local = "https://example.org/local"
        let remote = "https://example.org/remote"
        func split(_ ratio: Double, _ url: String) -> LayoutDocument.Pane {
            .split(
                axis: .vertical, ratio: ratio, a: workspace.tabs[0].panes,
                b: .leaf(LayoutDocument.Terminal(cwd: nil, page: .init(url: url, token: 42))))
        }
        var initial = workspace
        initial.tabs[0].panes = split(0.5, local)
        try server.store(LayoutDocument(workspaces: [initial]), on: nil)
        let stored = try #require(server.documents[nil])
        let launch = LayoutSync.launch(
            local: StoredDocument(json: stored.json, version: stored.version), copies: [], machines: nil)
        let shown = Shown()
        shown.workspaces[nil] = [initial]
        let sync = sync(
            launch, capture: shown.capture,
            apply: { machine, document in
                {
                    shown.apply(machine, document)
                    // A retained page keeps its local URL without a new agent navigation.
                    shown.workspaces[nil]?[0].tabs[0].panes = document.workspaces[0].tabs[0].panes.mapTerminals {
                        $0.page == nil ? $0 : LayoutDocument.Terminal(cwd: nil, page: .init(url: local, token: 42))
                    }
                }
            })
        shown.sync = sync
        await settle(sync)

        var reread = initial
        reread.tabs[0].panes = pageChanged ? split(0.5, remote) : split(0.5.nextUp, local)
        if pageChanged {
            try server.store(LayoutDocument(workspaces: [reread]), on: nil)
        } else {
            server.documents[nil]?.json = try LayoutDocument(workspaces: [reread]).encoded()
        }
        for ratio in [0.75, 0.25] {
            shown.workspaces[nil]?[0].tabs[0].panes = split(ratio, local)
            sync.layoutChanged()
            await sync.documentsMissed()?.value
            await settle(sync)
            #expect(shown.workspaces[nil]?[0].tabs[0].panes == split(ratio, local))
            #expect(server.stored(nil)?.workspaces[0].tabs[0].panes == split(ratio, pageChanged ? remote : local))
        }
    }

    @Test(arguments: [nil, "spec"])
    func aPageParentAnOlderAppDropped_isWrittenBackOnce_besideThatAppsChange(name: String?) async throws {
        func workspace(_ record: PaneRecord?, at url: String = "http://localhost:3000") -> LayoutDocument.Workspace {
            var workspace = opened
            let page = LayoutDocument.Page(url: url, token: 42)
            workspace.tabs[0].drawers.right = LayoutDocument.Terminal(cwd: "/repo", record: record, page: page)
            return workspace
        }
        let opened = Self.workspace("/repo", terminal: "t1")
        let mine = workspace(PaneRecord(name: name, parentAddress: "id-mac/t1", outlivesParent: true))
        try server.store(LayoutDocument(workspaces: [mine]), on: nil)
        let stored = try #require(server.documents[nil])
        let launch = LayoutSync.launch(
            local: StoredDocument(json: stored.json, version: stored.version), copies: [], machines: nil)
        let shown = Shown()
        shown.workspaces[nil] = [mine]
        let sync = sync(
            launch, capture: shown.capture,
            apply: { machine, document in
                {
                    shown.apply(machine, document)
                    shown.workspaces[machine]?[0].tabs[0].drawers = mine.tabs[0].drawers
                }
            })
        sync.layoutChanged()
        await settle(sync)
        let writes = server.writes.count

        let there = "http://localhost:3000/opened-there"
        var older = workspace(name.map { PaneRecord(name: $0, outlivesParent: true) }, at: there)
        older.tabs[0].name = "renamed there"
        try server.store(LayoutDocument(workspaces: [older]), on: nil)
        await sync.documentsMissed()?.value
        await settle(sync)

        let written = try #require(server.stored(nil)?.workspaces.first?.tabs.first)
        #expect(written.drawers.right?.page?.parent == "id-mac/t1", "the page lost its parent to an older app's write")
        #expect(written.drawers.right?.record == mine.tabs[0].drawers.right?.record)
        #expect(written.drawers.right?.page?.url == there, "writing the parent back undid the older app's navigation")
        #expect(written.name == "renamed there")
        await sync.documentsMissed()?.value
        await settle(sync)
        #expect(server.writes.count == writes + 1)
    }

    private func settle(_ sync: LayoutSync) async {
        clock.advance(by: LayoutRecorder.settleDelay)
        await sync.pendingWrite?.value
    }

    @Test func aLaunchBeforeAnotherMachineIsListed_leavesItsPagesInItsDocument() async throws {
        var air = Self.workspace("/air", terminal: "t1")
        let page = LayoutDocument.Terminal(
            cwd: "/air", record: PaneRecord(name: "preview", parentAddress: "id-air/t9"),
            page: LayoutDocument.Page(url: "http://localhost:3000", token: 40))
        air.tabs[0].panes = .split(axis: .vertical, ratio: 0.5, a: air.tabs[0].panes, b: .leaf(page))
        try server.store(LayoutDocument(workspaces: [air]), on: "id-air")
        let launch = LayoutSync.launch(local: nil, copies: [try copy(of: "air")], machines: nil)
        let restore = LayoutRestore(
            document: launch.local, elsewhere: launch.elsewhere, live: [], views: [], configs: [])
        let shown = Shown()
        shown.workspaces["id-air"] = restore.windows.flatMap(\.workspaces).map(\.layout)
        let sync = sync(launch, capture: shown.capture)

        await sync.machinesChanged([TerminalKit.Machine(id: "id-air", name: "air", state: .connected)])?.value
        await settle(sync)

        #expect(server.stored("id-air")?.workspaces == [air], "the launch wrote the page out of the other Mac's layout")
        #expect(server.writes.isEmpty)
    }

    @Test func anotherMachinesCopyShowsAtLaunch_withItsAddressesAsThisMacsServerNamesThem() throws {
        let air = Self.workspace("/air", terminal: "t7")
        try server.store(LayoutDocument(workspaces: [air], core: "air-core"), on: "id-air")

        let launch = LayoutSync.launch(local: nil, copies: [try copy(of: "air")], machines: nil)

        #expect(launch.elsewhere.map(\.machineID) == ["id-air"])
        let shown = try #require(launch.elsewhere.first?.workspaces.first)
        #expect(shown.key == air.key)
        #expect(shown.tabs.flatMap(\.terminals).map(\.terminal) == ["air/t7"])
        #expect(launch.restored["id-air"]?.seed?.version == 1)
    }

    @Test func aCopiedWorkspaceThisMacsDocumentAlsoHoldsShowsOnce() throws {
        let both = Self.workspace("/both")
        try server.store(LayoutDocument(workspaces: [both]), on: "id-air")
        let local = StoredDocument(json: try LayoutDocument(workspaces: [both]).encoded(), version: 3)

        let launch = LayoutSync.launch(local: local, copies: [try copy(of: "air")], machines: nil)

        #expect(launch.local.workspaces.map(\.key) == [both.key])
        #expect(launch.elsewhere.flatMap(\.workspaces).isEmpty)
    }

    @Test func anAddressRoundTripsThroughAWrite_storedBareAndQualifiedOnRead() async throws {
        let air = Self.workspace("/air", terminal: "t7")
        try server.store(LayoutDocument(workspaces: [air], core: "air-core"), on: "id-air")
        let launch = LayoutSync.launch(local: nil, copies: [try copy(of: "air")], machines: nil)
        var shown = try #require(launch.elsewhere.first?.workspaces.first)
        shown.tabs[0].drawers.bottom = LayoutDocument.Terminal(cwd: "/air", terminal: "air/t8")
        let sync = sync(launch) { machine in LayoutDocument(workspaces: machine == "id-air" ? [shown] : []) }

        sync.layoutChanged()
        await settle(sync)

        let written = try #require(server.stored("id-air"))
        #expect(written.workspaces[0].tabs[0].terminals.map(\.terminal) == ["t7", "t8"])
        #expect(written.core == "air-core")
        let reread = LayoutSync.launch(local: nil, copies: [try copy(of: "air")], machines: nil)
        #expect(reread.elsewhere[0].workspaces[0].tabs[0].terminals.map(\.terminal) == ["air/t7", "air/t8"])
    }

    @Test func aPaneThisMacRunsIsNeverWrittenIntoAnotherMachinesDocument() async throws {
        try server.store(LayoutDocument(workspaces: [Self.workspace("/air", terminal: "t7")]), on: "id-air")
        let launch = LayoutSync.launch(local: nil, copies: [try copy(of: "air")], machines: nil)
        var shown = try #require(launch.elsewhere.first?.workspaces.first)
        shown.tabs[0].drawers.bottom = LayoutDocument.Terminal(cwd: "/air", terminal: "t12")
        let sync = sync(launch) { machine in LayoutDocument(workspaces: machine == "id-air" ? [shown] : []) }

        sync.layoutChanged()
        await settle(sync)

        let written = try #require(server.stored("id-air"))
        #expect(written.workspaces[0].tabs[0].terminals.map(\.terminal) == ["t7", nil])
    }

    @Test func editingAnotherMachinesWorkspaceWritesOnlyThatMachinesDocument() async throws {
        let mine = Self.workspace("/mine")
        try server.store(LayoutDocument(workspaces: [mine]), on: nil)
        try server.store(LayoutDocument(workspaces: [Self.workspace("/air", terminal: "t7")]), on: "id-air")
        let local = StoredDocument(json: server.documents[nil]?.json, version: 1)
        let launch = LayoutSync.launch(local: local, copies: [try copy(of: "air")], machines: nil)
        var air = launch.elsewhere[0].workspaces
        let sync = sync(launch) { machine in LayoutDocument(workspaces: machine == "id-air" ? air : [mine]) }
        sync.layoutChanged()
        await settle(sync)
        server.writes = []

        air[0].tabs.append(Self.workspace("/air/b", terminal: "air/t9").tabs[0])
        sync.layoutChanged()
        await settle(sync)

        #expect(server.writes == ["id-air"])
        #expect(server.stored("id-air")?.workspaces[0].tabs.count == 2)
        #expect(server.stored(nil)?.workspaces.map(\.key) == [mine.key])
    }

    @Test func anUnchangedMachineIsNotWrittenAtLaunch() async throws {
        try server.store(LayoutDocument(workspaces: [Self.workspace("/air", terminal: "t7")]), on: "id-air")
        let launch = LayoutSync.launch(local: nil, copies: [try copy(of: "air")], machines: nil)
        let air = launch.elsewhere[0].workspaces
        let sync = sync(launch) { machine in LayoutDocument(workspaces: machine == "id-air" ? air : []) }

        sync.layoutChanged()
        await settle(sync)

        #expect(!server.writes.contains("id-air"))
    }

    @Test func windowsThatSplitAMachinesWorkspaces_neverWriteTheirOrderOverItsOwnAtLaunch() async throws {
        let workspaces = ["/a", "/b", "/c", "/d"].map { Self.workspace($0) }
        try server.store(LayoutDocument(workspaces: workspaces), on: nil)
        let stored = try #require(server.documents[nil])
        let launch = LayoutSync.launch(
            local: StoredDocument(json: stored.json, version: stored.version), copies: [], machines: nil)
        let byWindow = [0, 2, 1, 3].map { workspaces[$0] }
        let sync = sync(launch) { machine in LayoutDocument(workspaces: machine == nil ? byWindow : []) }

        sync.layoutChanged()
        await settle(sync)

        #expect(server.stored(nil)?.workspaces.map(\.folder) == ["/a", "/b", "/c", "/d"])
    }

    @Test func aMachineThisMacShowedNothingOfKeepsItsWorkspaces_whenThisMacFirstWritesIt() async throws {
        let theirs = Self.workspace("/air", terminal: "t7")
        try server.store(LayoutDocument(workspaces: [theirs]), on: "id-air")
        var air: [LayoutDocument.Workspace] = []
        let sync = sync(LayoutSync.Launch()) { machine in LayoutDocument(workspaces: machine == "id-air" ? air : []) }
        await sync.machinesChanged([TerminalKit.Machine(id: "id-air", name: "air", state: .connected)])?.value

        let added = Self.workspace("/air/new")
        air = [added]
        sync.layoutChanged()
        await settle(sync)

        #expect(server.stored("id-air")?.workspaces.map(\.key) == [added.key, theirs.key])
    }

    @Test func aWriteAnotherMacMadeSinceTheCopyMergesInsteadOfBeingWrittenOver() async throws {
        let first = Self.workspace("/air/a", terminal: "t1")
        try server.store(LayoutDocument(workspaces: [first]), on: "id-air")
        let launch = LayoutSync.launch(local: nil, copies: [try copy(of: "air")], machines: nil)
        let other = Self.workspace("/air/other")
        try server.store(LayoutDocument(workspaces: [first, other]), on: "id-air")
        let mine = Self.workspace("/air/mine")
        let air = launch.elsewhere[0].workspaces + [mine]
        let sync = sync(launch) { machine in LayoutDocument(workspaces: machine == "id-air" ? air : []) }

        sync.layoutChanged()
        await settle(sync)

        #expect(server.stored("id-air")?.workspaces.map(\.key) == [first.key, mine.key, other.key])
    }

    @Test func aMachineComingBackIsRereadAndItsCopyKept() async throws {
        try server.store(LayoutDocument(workspaces: [Self.workspace("/air")]), on: "id-air")
        let sync = sync(LayoutSync.Launch()) { _ in LayoutDocument(workspaces: []) }

        await sync.machinesChanged([TerminalKit.Machine(id: "id-air", name: "air", state: .unreachable)])?.value
        #expect(server.reads.isEmpty)

        await sync.machinesChanged([TerminalKit.Machine(id: "id-air", name: "air", state: .connected)])?.value
        #expect(server.reads == ["id-air"])
        #expect(server.copies["id-air"]?.version == 1)
    }

    @Test func aDocumentEventAboveTheHeldVersionRereads_andOneAtItIsTheEchoOfThisMacsWrite() async throws {
        try server.store(LayoutDocument(workspaces: [Self.workspace("/air")]), on: "id-air")
        let sync = sync(LayoutSync.Launch()) { _ in LayoutDocument(workspaces: []) }
        await sync.machinesChanged([TerminalKit.Machine(id: "id-air", name: "air", state: .connected)])?.value
        server.reads = []

        #expect(sync.documentChanged(DocumentChange(name: LayoutDocument.name, machine: "air", version: 1)) == nil)
        #expect(sync.documentChanged(DocumentChange(name: "other", machine: "air", version: 5)) == nil)
        await sync.documentChanged(DocumentChange(name: LayoutDocument.name, machine: "air", version: 2))?.value

        #expect(server.reads == ["id-air"])
    }

    @Test func aMissedNotificationRereadsEveryReachableMachine() async throws {
        let sync = sync(LayoutSync.Launch()) { _ in LayoutDocument(workspaces: []) }
        await sync.machinesChanged([
            TerminalKit.Machine(id: "id-air", name: "air", state: .connected),
            TerminalKit.Machine(id: "id-pro", name: "pro", state: .unreachable),
        ])?.value
        server.reads = []

        await sync.documentsMissed()?.value

        #expect(Set(server.reads) == [nil, "id-air"])
    }

    @Test func aCopiedWorkspaceHiddenAsADuplicateStaysInItsMachinesDocument() async throws {
        let both = Self.workspace("/both")
        let air = Self.workspace("/air", terminal: "t7")
        try server.store(LayoutDocument(workspaces: [both, air]), on: "id-air")
        let local = StoredDocument(json: try LayoutDocument(workspaces: [both]).encoded(), version: 0)
        let launch = LayoutSync.launch(local: local, copies: [try copy(of: "air")], machines: nil)
        var shown = launch.elsewhere[0].workspaces
        shown[0].tabs[0].drawers.bottom = LayoutDocument.Terminal(cwd: "/air", terminal: "air/t8")
        let sync = sync(launch) { machine in LayoutDocument(workspaces: machine == "id-air" ? shown : [both]) }

        sync.layoutChanged()
        await settle(sync)

        #expect(server.stored("id-air")?.workspaces.map(\.key) == [both.key, air.key])
    }

    @Test func aChangeMadeWhileAMachineWasAwayIsWrittenWhenItComesBack() async throws {
        try server.store(LayoutDocument(workspaces: [Self.workspace("/air", terminal: "t7")]), on: "id-air")
        let launch = LayoutSync.launch(local: nil, copies: [try copy(of: "air")], machines: nil)
        var air = launch.elsewhere[0].workspaces
        let sync = sync(launch) { machine in LayoutDocument(workspaces: machine == "id-air" ? air : []) }
        server.down = ["id-air"]
        await sync.machinesChanged([TerminalKit.Machine(id: "id-air", name: "air", state: .unreachable)])?.value
        air[0].tabs.append(Self.workspace("/air/b").tabs[0])
        sync.layoutChanged()
        await settle(sync)
        #expect(server.stored("id-air")?.workspaces[0].tabs.count == 1)

        server.down = []
        await sync.machinesChanged([TerminalKit.Machine(id: "id-air", name: "air", state: .connected)])?.value
        await settle(sync)

        #expect(server.stored("id-air")?.workspaces[0].tabs.count == 2)
    }

    @Test func aMachineKnownOnlyFromItsCopyIsNotRereadOnAMissed() async throws {
        try server.store(LayoutDocument(workspaces: [Self.workspace("/air")]), on: "id-air")
        let launch = LayoutSync.launch(local: nil, copies: [try copy(of: "air")], machines: nil)
        let sync = sync(launch) { _ in LayoutDocument(workspaces: []) }

        await sync.documentsMissed()?.value

        #expect(server.reads == [nil])
    }

    @Test func aRemovedMachineIsNeverWrittenAgain() async throws {
        try server.store(LayoutDocument(workspaces: [Self.workspace("/air", terminal: "t7")]), on: "id-air")
        let launch = LayoutSync.launch(local: nil, copies: [try copy(of: "air")], machines: nil)
        var air = launch.elsewhere[0].workspaces
        let sync = sync(launch) { machine in LayoutDocument(workspaces: machine == "id-air" ? air : []) }

        await sync.machinesChanged([])?.value
        air[0].tabs.append(Self.workspace("/air/b").tabs[0])
        sync.layoutChanged()
        await settle(sync)

        #expect(!server.writes.contains("id-air"))
    }

    @Test func aMachineThatTakesARemovedOnesNameKeepsItsOwnLayout() async throws {
        try server.store(LayoutDocument(workspaces: [Self.workspace("/old", terminal: "t7")]), on: "id-air")
        let launch = LayoutSync.launch(local: nil, copies: [try copy(of: "air")], machines: nil)
        var air = launch.elsewhere[0].workspaces
        let sync = sync(launch) { machine in LayoutDocument(workspaces: machine == "id-air" ? air : []) }
        await sync.machinesChanged([TerminalKit.Machine(id: "id-air", name: "air", state: .connected)])?.value
        let theirs = Self.workspace("/new")
        server.documents["id-other"] = (try LayoutDocument(workspaces: [theirs]).encoded(), 1)
        server.writes = []

        await sync.machinesChanged([TerminalKit.Machine(id: "id-other", name: "air", state: .connected)])?.value
        air[0].tabs.append(Self.workspace("/old/b").tabs[0])
        sync.layoutChanged()
        await settle(sync)

        #expect(server.stored("id-other")?.workspaces.map(\.key) == [theirs.key])
        #expect(!server.writes.contains("id-air"))
    }

    @Test func aRenamedMachineKeepsItsSlot_writesItsAddressesBare_andKeepsItsCopyUnderTheNewName() async throws {
        try server.store(LayoutDocument(workspaces: [Self.workspace("/air", terminal: "t7")]), on: "id-air")
        let launch = LayoutSync.launch(local: nil, copies: [try copy(of: "air")], machines: nil)
        var air = launch.elsewhere[0].workspaces
        let sync = sync(launch) { machine in LayoutDocument(workspaces: machine == "id-air" ? air : []) }
        await sync.machinesChanged([TerminalKit.Machine(id: "id-air", name: "air", state: .connected)])?.value

        await sync.machinesChanged([TerminalKit.Machine(id: "id-air", name: "laptop", state: .connected)])?.value
        air[0].tabs[0].drawers.bottom = LayoutDocument.Terminal(cwd: "/air", terminal: "laptop/t8")
        air[0].tabs[0].panes = .leaf(LayoutDocument.Terminal(cwd: "/air", terminal: "laptop/t7"))
        sync.layoutChanged()
        await settle(sync)

        #expect(server.stored("id-air")?.workspaces[0].tabs[0].terminals.map(\.terminal) == ["t7", "t8"])
        let kept = try #require(server.copies["id-air"])
        #expect(kept.version == server.documents["id-air"]?.version)
        server.reads = []
        await sync.documentChanged(DocumentChange(name: LayoutDocument.name, machine: "laptop", version: 9))?.value
        #expect(server.reads == ["id-air"])
    }

    @Test func aCopyOfAMachineRenamedWhileTheAppWasClosed_showsUnderTheNameItsServerAnswersToNow() throws {
        try server.store(LayoutDocument(workspaces: [Self.workspace("/air", terminal: "t7")]), on: "id-air")
        let renamed = [TerminalKit.Machine(id: "id-air", name: "laptop", state: .connected)]

        let launch = LayoutSync.launch(local: nil, copies: [try copy(of: "air")], machines: renamed)

        #expect(launch.elsewhere.map(\.machineID) == ["id-air"])
        #expect(launch.elsewhere[0].workspaces[0].tabs.flatMap(\.terminals).map(\.terminal) == ["laptop/t7"])
        #expect(launch.restored["id-air"]?.machineName == "laptop")
    }

    @Test func aCopyOfAMachineRemovedWhileTheAppWasClosed_showsNothing() throws {
        try server.store(LayoutDocument(workspaces: [Self.workspace("/air", terminal: "t7")]), on: "id-air")

        let launch = LayoutSync.launch(local: nil, copies: [try copy(of: "air")], machines: [])

        #expect(launch.elsewhere.isEmpty)
        #expect(launch.restored["id-air"] == nil)
    }

    private static func newer() -> Data { Data(#"{"schema": 99, "workspaces": []}"#.utf8) }

    @Test func aCopyANewerAppWrote_marksItsMachineAtLaunch_andGoesWhenTheMachineIsRemoved() async throws {
        let copy = LayoutCopies.Copy(machineID: "id-air", machine: "air", version: 3, json: Self.newer())
        let launch = LayoutSync.launch(local: nil, copies: [copy], machines: nil)
        let sync = sync(launch) { _ in LayoutDocument(workspaces: []) }
        var heard = 0
        sync.onNewerLayoutsChanged = { heard += 1 }

        #expect(launch.elsewhere.isEmpty)
        #expect(sync.newerLayouts == ["id-air"])

        await sync.machinesChanged([])?.value

        #expect(sync.newerLayouts.isEmpty)
        #expect(heard == 1)
    }

    @Test func aRereadThatFindsANewerApp_marksItsMachine_andNeverWritesIt() async throws {
        try server.store(LayoutDocument(workspaces: [Self.workspace("/air")]), on: "id-air")
        let launch = LayoutSync.launch(local: nil, copies: [try copy(of: "air")], machines: nil)
        let air = launch.elsewhere[0].workspaces
        let sync = sync(launch) { machine in LayoutDocument(workspaces: machine == "id-air" ? air : []) }
        var heard = 0
        sync.onNewerLayoutsChanged = { heard += 1 }
        server.documents["id-air"] = (Self.newer(), 2)

        await sync.documentChanged(DocumentChange(name: LayoutDocument.name, machine: "air", version: 2))?.value

        #expect(sync.newerLayouts == ["id-air"])
        #expect(heard == 1)
        #expect(!server.writes.contains("id-air"))
    }

    @Test func aRereadThatFindsANewerApp_leavesTheMachinesTabsUnknown() async throws {
        try server.store(LayoutDocument(workspaces: [Self.workspace("/air")]), on: "id-air")
        let sync = sync(LayoutSync.Launch()) { _ in LayoutDocument(workspaces: []) }
        await sync.machinesChanged([TerminalKit.Machine(id: "id-air", name: "air", state: .connected)])?.value
        try #require(sync.currentLayout(of: "id-air") != nil)
        server.documents["id-air"] = (Self.newer(), 2)

        await sync.documentChanged(DocumentChange(name: LayoutDocument.name, machine: "air", version: 2))?.value

        #expect(sync.currentLayout(of: "id-air") == nil, "a document a newer app replaced still said which tabs exist")
    }

    @Test func aVersionHeardOfButNotYetRead_withholdsTheOlderCopyUntilTheReadLands() async throws {
        var mac = Self.workspace("/mac")
        try server.store(LayoutDocument(workspaces: [mac]), on: nil)
        let stored = try #require(server.documents[nil])
        let launch = LayoutSync.launch(
            local: StoredDocument(json: stored.json, version: stored.version), copies: [], machines: nil)
        let sync = sync(launch) { _ in LayoutDocument(workspaces: [mac]) }
        try #require(sync.currentLayout(of: nil) != nil)
        mac.tabs.append(Self.tab("t2"))
        try server.store(LayoutDocument(workspaces: [mac]), on: nil)
        let (gate, release) = AsyncStream<Void>.makeStream()
        server.readGate = gate

        let reread = sync.documentChanged(DocumentChange(name: LayoutDocument.name, machine: nil, version: 2))
        for _ in 0..<1000 where !server.reads.contains(nil) { await Task.yield() }
        #expect(sync.currentLayout(of: nil) == nil, "a copy older than a heard version read as the document")
        #expect(sync.settling(of: nil) == .catchingUp)

        release.yield()
        release.finish()
        await reread?.value
        #expect(Self.tabs(sync.currentLayout(of: nil)) == Set(mac.tabs.map(\.key)))
    }

    @Test func aHeardVersionWhoseReadFails_isReadAgainAfterABackoff_withNoOtherEvent() async throws {
        var mac = Self.workspace("/mac")
        try server.store(LayoutDocument(workspaces: [mac]), on: nil)
        let stored = try #require(server.documents[nil])
        let launch = LayoutSync.launch(
            local: StoredDocument(json: stored.json, version: stored.version), copies: [], machines: nil)
        let sync = sync(launch) { _ in LayoutDocument(workspaces: [mac]) }
        mac.tabs.append(Self.tab("t2"))
        try server.store(LayoutDocument(workspaces: [mac]), on: nil)
        server.failingReads = 1

        await sync.documentChanged(DocumentChange(name: LayoutDocument.name, machine: nil, version: 2))?.value
        #expect(sync.settling(of: nil) == .catchingUp)
        clock.advance(by: LayoutRecorder.settleDelay)
        for _ in 0..<1000 where server.reads.count < 2 || sync.currentLayout(of: nil) == nil { await Task.yield() }

        #expect(server.reads.count == 2, "a failed read was never tried again")
        #expect(Self.tabs(sync.currentLayout(of: nil)) == Set(mac.tabs.map(\.key)))
    }

    @Test func aLayoutIsSettledOnlyOnceEveryChangeThisMacMadeIsWritten() async throws {
        let mac = Self.workspace("/mac")
        try server.store(LayoutDocument(workspaces: [mac]), on: nil)
        let stored = try #require(server.documents[nil])
        let launch = LayoutSync.launch(
            local: StoredDocument(json: stored.json, version: stored.version), copies: [], machines: nil)
        var shown = [mac]
        let sync = sync(launch) { machine in LayoutDocument(workspaces: machine == nil ? shown : []) }
        sync.layoutChanged()
        await settle(sync)
        try #require(sync.settling(of: nil) == .settled(LayoutDocument(workspaces: shown)))

        shown[0].tabs.append(Self.tab("t2"))
        sync.layoutChanged()
        #expect(sync.settling(of: nil) == .catchingUp, "a tab waiting to be written read as missing from the document")

        await settle(sync)
        #expect(sync.settling(of: nil) == .settled(LayoutDocument(workspaces: shown)))
    }

    @Test func aRereadIsSettledOnlyOnceTheWindowsShowWhatItRead() async throws {
        var air = Self.workspace("/air", terminal: "t1")
        try server.store(LayoutDocument(workspaces: [air]), on: "id-air")
        let launch = LayoutSync.launch(local: nil, copies: [try copy(of: "air")], machines: nil)
        let shown = Shown()
        shown.workspaces["id-air"] = launch.elsewhere.first?.workspaces
        var gate: AsyncStream<Void>?
        var isApplying = false
        let sync = sync(
            launch, capture: shown.capture,
            apply: { machine, document in
                isApplying = true
                if let gate { for await _ in gate { break } }
                return { shown.apply(machine, document) }
            })
        shown.sync = sync
        await sync.machinesChanged([TerminalKit.Machine(id: "id-air", name: "air", state: .connected)])?.value
        await settle(sync)
        guard case .settled = sync.settling(of: "id-air") else {
            Issue.record("the machine's layout never settled")
            return
        }
        air.tabs.append(Self.tab("t2"))
        try server.store(LayoutDocument(workspaces: [air]), on: "id-air")
        let (held, release) = AsyncStream<Void>.makeStream()
        (gate, isApplying) = (held, false)

        let reread = sync.documentChanged(DocumentChange(name: LayoutDocument.name, machine: "air", version: 2))
        for _ in 0..<1000 where !isApplying { await Task.yield() }
        try #require(isApplying)
        #expect(sync.settling(of: "id-air") == .catchingUp, "a document the windows did not show yet read as settled")

        release.yield()
        release.finish()
        await reread?.value
        await settle(sync)
        guard case .settled(let layout) = sync.settling(of: "id-air") else {
            Issue.record("a shown reread never settled")
            return
        }
        #expect(Self.tabs(layout) == Set(air.tabs.map(\.key)))
    }

    @Test func aSaveThatFindsANewerAppAfterItsMachineWasRemoved_marksNothing() async throws {
        try server.store(LayoutDocument(workspaces: [Self.workspace("/air", terminal: "t7")]), on: "id-air")
        let launch = LayoutSync.launch(local: nil, copies: [try copy(of: "air")], machines: nil)
        var air = launch.elsewhere[0].workspaces
        let sync = sync(launch) { machine in LayoutDocument(workspaces: machine == "id-air" ? air : []) }
        server.documents["id-air"] = (Self.newer(), 2)
        let (gate, release) = AsyncStream<Void>.makeStream()
        server.readGate = gate
        air[0].tabs.append(Self.workspace("/air/b").tabs[0])

        sync.layoutChanged()
        clock.advance(by: LayoutRecorder.settleDelay)
        for _ in 0..<1000 where !server.reads.contains("id-air") { await Task.yield() }
        try #require(server.reads.contains("id-air"))
        await sync.machinesChanged([])?.value
        release.yield()
        release.finish()
        await sync.pendingWrite?.value

        #expect(sync.newerLayouts.isEmpty)
    }

    @Test func aNewerDocumentAnEventNamedDuringASave_marksItsMachine_andIsNeverWrittenOver() async throws {
        try server.store(LayoutDocument(workspaces: [Self.workspace("/air", terminal: "t7")]), on: "id-air")
        let launch = LayoutSync.launch(local: nil, copies: [try copy(of: "air")], machines: nil)
        var air = launch.elsewhere[0].workspaces
        let sync = sync(launch) { machine in LayoutDocument(workspaces: machine == "id-air" ? air : []) }
        server.afterWrite = {
            self.server.afterWrite = nil
            self.server.documents["id-air"] = (Self.newer(), 3)
            _ = sync.documentChanged(DocumentChange(name: LayoutDocument.name, machine: "air", version: 3))
        }
        air[0].tabs.append(Self.workspace("/air/b").tabs[0])

        sync.layoutChanged()
        await settle(sync)

        #expect(sync.newerLayouts == ["id-air"])
        air[0].tabs.append(Self.workspace("/air/c").tabs[0])
        sync.layoutChanged()
        await settle(sync)
        #expect(server.documents["id-air"]?.json == Self.newer())
    }

    enum AwayChange: String, CaseIterable { case none, placesAFloat, closesTheTab }

    @Test(arguments: AwayChange.allCases)
    func aSplitMadeWhileAnotherMacWasAwayStays(_ change: AwayChange) async throws {
        let air = Self.workspace("/air", terminal: "t92d")
        let other = Self.workspace("/other", terminal: "t1")
        try server.store(LayoutDocument(workspaces: [air, other]), on: "id-air")

        let onPro = Shown()
        let launch = LayoutSync.launch(local: nil, copies: [try copy(of: "air")], machines: nil)
        onPro.workspaces["id-air"] = launch.elsewhere.first?.workspaces
        let pro = sync(
            launch, capture: onPro.capture, apply: { machine, document in { onPro.apply(machine, document) } })
        onPro.sync = pro
        await pro.machinesChanged([TerminalKit.Machine(id: "id-air", name: "air", state: .connected)])?.value
        await settle(pro)
        pro.machinesChanged([TerminalKit.Machine(id: "id-air", name: "air", state: .unreachable)])

        let onAir = Shown()
        onAir.workspaces[nil] = [air, other]
        let api = server.documentsAPI
        let airSync = LayoutSync(
            documents: LayoutSync.Documents(
                read: { _ in try await api.read("id-air") }, write: { try await api.write("id-air", $1, $2) }),
            restored: [:], clock: clock, capture: onAir.capture,
            apply: { machine, document in { onAir.apply(machine, document) } }, keepCopy: { _ in })
        onAir.sync = airSync
        await airSync.documentsMissed()?.value
        await settle(airSync)
        onAir.workspaces[nil]?[0].tabs[0].panes = .split(
            axis: .horizontal, ratio: 0.5, a: air.tabs[0].panes,
            b: .leaf(LayoutDocument.Terminal(cwd: "/air", terminal: "t9gw")))
        airSync.layoutChanged()
        await settle(airSync)
        func terminals(_ layout: LayoutDocument?) -> [String] {
            layout?.workspaces.flatMap(\.tabs).flatMap(\.terminals).compactMap(\.terminal) ?? []
        }
        #expect(terminals(server.stored("id-air")).contains("t9gw"), "the split was written")

        switch change {
        case .none: break
        case .placesAFloat:
            onPro.workspaces["id-air"]?[0].tabs[0].floats = [
                LayoutDocument.Float(pane: LayoutDocument.Terminal(cwd: "/air", terminal: "air/t9h0"))
            ]
        case .closesTheTab: onPro.workspaces["id-air"]?.removeFirst()
        }
        pro.layoutChanged()
        await pro.machinesChanged([TerminalKit.Machine(id: "id-air", name: "air", state: .connected)])?.value
        await settle(pro)
        await airSync.documentsMissed()?.value
        await settle(airSync)

        #expect(terminals(server.stored("id-air")).contains("t9gw"), "the document lost the split")
        #expect(terminals(onAir.capture(nil)).contains("t9gw"), "the Mac that made the split dropped its pane")
    }
}
