import Foundation
import LayoutKit
import ServerKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit
@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct OrphanPlacerSharedMachineTests {
    private static let machineID = "box-core"
    private static let address = "box/t9"

    private static func machine(os: String?) -> ServerMachine {
        ServerMachine(
            id: machineID, name: "box", state: "connected",
            facts: ServerMachineFacts(home: nil, shell: nil, integration: nil, os: os))
    }

    // One Mac that added the machine: what it shows of the machine's document, and its own slot and placer.
    private final class Mac: OrphanAdopter {
        private let server = TerminalServer(
            executable: URL(fileURLWithPath: "/nonexistent/zenterm-server"), session: nil)
        private let clock = ManualClock()
        private let slot: LayoutSyncSlot
        private var written = LayoutDocument(workspaces: [])
        var shown = LayoutDocument(workspaces: [])
        var live: [LiveTerminal] = []
        var closedHere: Set<UUID> = []
        private(set) var adopted: [OrphanPlacement] = []
        let holdsRecoveredWorkspace = true
        let configuredFolders: [(UUID, URL)] = []
        private lazy var placer = OrphanPlacer(
            server: { [server] in server }, adopters: { [unowned self] in [self] }, isOnlyInstance: { true },
            mayPlaceAppeared: { true },
            settling: { [unowned self] machine in
                guard machine == OrphanPlacerSharedMachineTests.machineID else { return .unknown }
                return shown == written ? .settled(shown) : .catchingUp
            }, clock: clock, list: { @MainActor [unowned self] _ in live }, core: { _ in "mac-core" })

        init(on documents: FakeLayoutDocumentServer, os: String? = "linux") {
            slot = documents.slot()
            server.machinesChanged([OrphanPlacerSharedMachineTests.machine(os: os)], at: 0)
        }

        func write() async throws {
            try await slot.save(shown)
            shown = slot.stored ?? LayoutDocument(workspaces: [])
            written = shown
            slot.shown(shown)
        }

        // A change of this Mac's not yet written is written instead, merged onto what the read found, as the app does.
        func read() async throws {
            _ = try await slot.refresh()
            guard shown == written else { return try await write() }
            shown = slot.stored ?? LayoutDocument(workspaces: [])
            written = shown
            slot.shown(shown)
        }

        // Two passes, the second once another Mac has had time to record a new tab.
        func placeAppeared() async {
            for wait in [0, LayoutRecorder.longestWait] {
                clock.advance(by: wait)
                placer.placeAppeared()
                await waitUntil("the placement pass to finish", timeout: .seconds(5)) { [placer] in !placer.isPlacing }
            }
        }

        func awaitsReattach(to address: String) -> Bool {
            shown.workspaces.contains { $0.tabs.contains { $0.terminals.contains { $0.terminal == address } } }
        }

        func adopt(_ orphan: LayoutRestore.Orphan, into placement: OrphanPlacement) -> Bool {
            guard orphan.machineID == OrphanPlacerSharedMachineTests.machineID, let key = orphan.tab else {
                return false
            }
            var workspaces = shown.workspaces
            switch placement {
            case .itsTab:
                guard let workspace = workspaces.firstIndex(where: { $0.tabs.contains { $0.key == key } }),
                    let tab = workspaces[workspace].tabs.firstIndex(where: { $0.key == key })
                else { return false }
                workspaces[workspace].tabs[tab].floats.append(LayoutDocument.Float(pane: orphan.terminal))
            case .itsWorkspace:
                guard let workspace = workspaces.firstIndex(where: { $0.key == orphan.workspace }),
                    !closedHere.contains(workspaces[workspace].key)
                else { return false }
                workspaces[workspace].tabs.append(
                    LayoutDocument.Tab(
                        key: key, name: nil, panes: .leaf(orphan.terminal), drawers: LayoutDocument.Drawers(),
                        floats: []))
            case .besidePane, .activeWorkspace, .newWorkspace: return false
            case .recoveredWorkspace: break
            }
            adopted.append(placement)
            shown = LayoutDocument(workspaces: workspaces, core: shown.core)
            return true
        }

        func adoptScratch(_ address: String, forTab key: UUID) -> Bool { false }
    }

    private static func tab(_ key: UUID = UUID(), floating address: String? = nil) -> LayoutDocument.Tab {
        LayoutDocument.Tab(
            key: key, name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: "/", terminal: nil)),
            drawers: LayoutDocument.Drawers(),
            floats: address.map { [LayoutDocument.Float(pane: LayoutDocument.Terminal(cwd: "/", terminal: $0))] } ?? [])
    }

    private static func workspace(_ key: UUID, tabs: [LayoutDocument.Tab]? = nil) -> LayoutDocument.Workspace {
        LayoutDocument.Workspace(
            key: key, folder: "/", configured: false, name: nil, pinnedName: nil, worktree: nil,
            tabs: tabs ?? [tab()])
    }

    private static func float(inTab tab: UUID, workspace: UUID?) -> LiveTerminal {
        LiveTerminal(
            address: address, cwd: "/",
            labels: ServerLabel.forPane(tab: tab, workspace: workspace).merging([ServerLabel.place: "float"]) { $1 })
    }

    private static func tabsHolding(_ address: String, in document: LayoutDocument?) -> [UUID] {
        (document?.workspaces ?? []).flatMap(\.tabs).flatMap { tab in
            tab.terminals.filter { $0.terminal == address }.map { _ in tab.key }
        }
    }

    private static func reopened(_ gone: UUID) -> UUID { LayoutRestore.Orphan.reopenedKey(of: gone) }

    private func macs(showing workspaces: [LayoutDocument.Workspace], os: String? = "linux") async throws
        -> (documents: FakeLayoutDocumentServer, a: Mac, b: Mac)
    {
        let documents = FakeLayoutDocumentServer()
        try documents.store(LayoutDocument(workspaces: workspaces))
        let (a, b) = (Mac(on: documents, os: os), Mac(on: documents, os: os))
        try await a.read()
        try await b.read()
        return (documents, a, b)
    }

    @Test func aFloatWhoseTabIsGone_opensAsOneTab_whenTwoMacsDecideBeforeEitherWrites() async throws {
        let (gone, first, labeled) = (UUID(), UUID(), UUID())
        let (documents, a, b) = try await macs(showing: [Self.workspace(first), Self.workspace(labeled)])
        a.live = [Self.float(inTab: gone, workspace: labeled)]
        b.live = a.live

        await a.placeAppeared()
        await b.placeAppeared()
        #expect(a.adopted == [.itsWorkspace], "a terminal on a machine no app runs on stayed unshown")
        #expect(b.adopted == [.itsWorkspace])
        try await a.write()
        try await b.write()
        try await a.read()

        #expect(Self.tabsHolding(Self.address, in: documents.document) == [Self.reopened(gone)])
        #expect(documents.document?.workspaces.first { $0.key == labeled }?.tabs.count == 2)
        #expect(a.shown == documents.document)
        #expect(b.shown == documents.document)

        await a.placeAppeared()
        await b.placeAppeared()
        #expect(a.adopted.count == 1 && b.adopted.count == 1, "a Mac reopened the tab a second time")
    }

    @Test func aFloatWhoseTabIsGone_isReopenedByOneMac_whenTheOtherReadsItsWriteFirst() async throws {
        let (gone, workspace) = (UUID(), UUID())
        let (documents, a, b) = try await macs(showing: [Self.workspace(workspace)])
        a.live = [Self.float(inTab: gone, workspace: workspace)]
        b.live = a.live

        await a.placeAppeared()
        try await a.write()
        try await b.read()
        await b.placeAppeared()

        #expect(b.adopted.isEmpty, "a Mac reopened a tab the document already holds")
        #expect(Self.tabsHolding(Self.address, in: documents.document) == [Self.reopened(gone)])
        #expect(b.shown == documents.document)
    }

    @Test func everyMacPicksTheSameWorkspace_soOneThatDoesNotShowItWaitsForTheDocument() async throws {
        let (gone, first, second) = (UUID(), UUID(), UUID())
        let (documents, a, b) = try await macs(showing: [Self.workspace(first), Self.workspace(second)])
        a.live = [Self.float(inTab: gone, workspace: UUID())]
        b.live = a.live
        b.closedHere = [first]

        await a.placeAppeared()
        await b.placeAppeared()
        #expect(b.adopted.isEmpty, "a Mac opened the tab in a workspace another Mac would not pick, or in Recovered")
        try await a.write()
        try await b.read()

        #expect(Self.tabsHolding(Self.address, in: documents.document) == [Self.reopened(gone)])
        #expect(b.shown == documents.document)
        #expect(documents.document?.workspaces.first?.tabs.map(\.key).contains(Self.reopened(gone)) == true)
    }

    @Test(arguments: [true, false])
    func aTabAnotherMacSavesLate_takesItsTerminalBack_soTheDocumentHoldsItOnce(reopenedIsWrittenFirst: Bool)
        async throws
    {
        let (late, workspace) = (UUID(), UUID())
        let (documents, a, b) = try await macs(showing: [Self.workspace(workspace)])
        a.shown = LayoutDocument(workspaces: [
            Self.workspace(workspace, tabs: a.shown.workspaces[0].tabs + [Self.tab(late, floating: Self.address)])
        ])
        b.live = [Self.float(inTab: late, workspace: workspace)]

        await b.placeAppeared()
        #expect(b.adopted == [.itsWorkspace])
        if reopenedIsWrittenFirst {
            try await b.write()
            try await a.read()
        } else {
            try await a.write()
            try await b.write()
        }
        try await b.read()
        try await a.read()

        #expect(Self.tabsHolding(Self.address, in: documents.document) == [late], "the terminal shows in two tabs")
        let tabs = documents.document?.workspaces.flatMap(\.tabs).map(\.key) ?? []
        #expect(!tabs.contains(Self.reopened(late)), "the reopened tab outlived the tab it stood in for")
        #expect(a.shown == documents.document)
        #expect(b.shown == documents.document)
    }

    @Test(arguments: ["macos", nil] as [String?])
    func aMachineThatMayRunItsOwnApp_keepsTheDecisionToItself(os: String?) async throws {
        let (gone, workspace) = (UUID(), UUID())
        let (_, a, _) = try await macs(showing: [Self.workspace(workspace)], os: os)
        a.live = [Self.float(inTab: gone, workspace: workspace)]

        await a.placeAppeared()

        #expect(a.adopted.isEmpty, "this Mac decided a tab was gone for a machine whose own app decides it")
    }
}
