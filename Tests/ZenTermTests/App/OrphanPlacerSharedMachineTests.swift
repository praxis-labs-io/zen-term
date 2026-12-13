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
    private static let terminal = "t9"

    // One app showing the machine's document, with its own slot and placer: the machine's own app, or one that added it.
    private final class AttachedApp: OrphanAdopter {
        private let server = TerminalServer(
            executable: URL(fileURLWithPath: "/nonexistent/zenterm-server"), session: nil)
        private let clock = ManualClock()
        private let slots: [String?: LayoutSyncSlot]
        private let machine: String?
        private let ids: LayoutDocument.ServerIDs
        private let helperMachine: String?
        private var written: [String?: LayoutDocument] = [:]
        private var layouts: [String?: LayoutDocument] = [:]
        var shown: LayoutDocument {
            get { layouts[machine] ?? LayoutDocument(workspaces: []) }
            set { layouts[machine] = newValue }
        }
        var live: [LiveTerminal] = []
        var closedHere: Set<UUID> = []
        private(set) var adopted: [OrphanPlacement] = []
        let holdsRecoveredWorkspace = true
        let configuredFolders: [(UUID, URL)] = []
        private lazy var placer = OrphanPlacer(
            server: { [server] in server }, adopters: { [unowned self] in [self] }, isOnlyInstance: { true },
            mayPlaceAppeared: { true },
            settling: { [unowned self] asked in
                guard let layout = layouts[asked] else { return .unknown }
                return layout == written[asked] ? .settled(layout) : .catchingUp
            }, clock: clock, list: { @MainActor [unowned self] _ in live }, core: { [ids] _ in ids.core })

        init(
            on documents: FakeLayoutDocumentServer, isTheMachinesOwn: Bool,
            helperDocuments: FakeLayoutDocumentServer? = nil
        ) {
            let box = OrphanPlacerSharedMachineTests.machineID
            let helper = "helper-core"
            let machine = isTheMachinesOwn ? nil : box
            let helperMachine = isTheMachinesOwn && helperDocuments != nil ? helper : nil
            var slots = [machine: documents.slot()]
            if let helperDocuments { slots[helperMachine] = helperDocuments.slot() }
            self.slots = slots
            self.machine = machine
            self.helperMachine = helperMachine
            let names = isTheMachinesOwn ? (helperDocuments == nil ? [:] : ["helper": helper]) : ["box": box]
            ids = LayoutDocument.ServerIDs(core: isTheMachinesOwn ? box : helper, byName: names)
            server.machinesChanged(
                names.map { ServerMachine(id: $0.value, name: $0.key, state: "connected") }, at: 0)
        }

        var address: String {
            LayoutDocument.seen(OrphanPlacerSharedMachineTests.terminal, from: name(of: machine), ids: ids)
        }

        func float(inTab tab: UUID, workspace: UUID?) -> LiveTerminal {
            let labels = ServerLabel.forPane(tab: tab, workspace: workspace)
            return LiveTerminal(address: address, cwd: "/", labels: labels.merging([ServerLabel.place: "float"]) { $1 })
        }

        func crossMachineFloat(inTab tab: UUID, workspace: UUID) -> LiveTerminal {
            var labels = float(inTab: tab, workspace: workspace).labels
            labels[ServerLabel.parent] = "\(OrphanPlacerSharedMachineTests.machineID)/t1"
            let address = LayoutDocument.seen(
                OrphanPlacerSharedMachineTests.terminal, from: name(of: helperMachine), ids: ids)
            return LiveTerminal(address: address, cwd: "/", labels: labels)
        }

        func write() async throws {
            for (owner, slot) in slots where layouts[owner] != written[owner] {
                try await write(slot, on: owner)
            }
        }

        // A change of this app's not yet written is written instead, merged onto what the read found, as the app does.
        func read() async throws {
            for (owner, slot) in slots {
                _ = try await slot.refresh()
                if layouts[owner] != written[owner] {
                    try await write(slot, on: owner)
                } else {
                    showStored(slot, on: owner)
                }
            }
        }

        // Two passes, the second once another app has had time to record a new tab.
        func placeAppeared() async {
            for wait in [0, LayoutRecorder.longestWait] {
                clock.advance(by: wait)
                placer.placeAppeared()
                await waitUntil("the placement pass to finish", timeout: .seconds(5)) { [placer] in !placer.isPlacing }
            }
        }

        var storedForm: LayoutDocument { shown.stored(on: name(of: machine), core: shown.core, ids: ids) }

        private func name(of machine: String?) -> String? {
            ids.byName.first { $0.value == machine }?.key
        }

        private func write(_ slot: LayoutSyncSlot, on owner: String?) async throws {
            guard let layout = layouts[owner] else { return }
            try await slot.save(layout.stored(on: name(of: owner), core: layout.core, ids: ids))
            showStored(slot, on: owner)
        }

        private func showStored(_ slot: LayoutSyncSlot, on owner: String?) {
            let stored = slot.stored ?? LayoutDocument(workspaces: [])
            slot.shown(stored)
            let shown = stored.seen(from: name(of: owner), ids: ids)
            layouts[owner] = shown
            written[owner] = shown
        }

        func awaitsReattach(to address: String) -> Bool {
            layouts.values.contains { layout in
                layout.workspaces.contains { $0.tabs.contains { $0.terminals.contains { $0.terminal == address } } }
            }
        }

        func adopt(_ orphan: LayoutRestore.Orphan, into placement: OrphanPlacement) -> Bool {
            guard let layout = layouts[orphan.machineID], let key = orphan.tab else { return false }
            var workspaces = layout.workspaces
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
            layouts[orphan.machineID] = LayoutDocument(workspaces: workspaces, core: layout.core)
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

    private static func tabsHoldingTheTerminal(in document: LayoutDocument?, at address: String = terminal) -> [UUID] {
        (document?.workspaces ?? []).flatMap(\.tabs).flatMap { tab in
            tab.terminals.filter { $0.terminal == address }.map { _ in tab.key }
        }
    }

    private static func reopened(_ gone: UUID) -> UUID { LayoutRestore.Orphan.reopenedKey(of: gone) }

    // `a` is the machine's own app when one runs there, else a second app that added the machine.
    private func apps(showing workspaces: [LayoutDocument.Workspace], theMachineRunsItsOwnApp: Bool) async throws
        -> (documents: FakeLayoutDocumentServer, a: AttachedApp, b: AttachedApp)
    {
        let documents = FakeLayoutDocumentServer()
        try documents.store(LayoutDocument(workspaces: workspaces))
        let a = AttachedApp(on: documents, isTheMachinesOwn: theMachineRunsItsOwnApp)
        let b = AttachedApp(on: documents, isTheMachinesOwn: false)
        try await a.read()
        try await b.read()
        return (documents, a, b)
    }

    @Test(arguments: [true, false])
    func aFloatWhoseTabIsGone_opensAsOneTab_whenTwoAppsDecideBeforeEitherWrites(theMachineRunsItsOwnApp: Bool)
        async throws
    {
        let (gone, first, labeled) = (UUID(), UUID(), UUID())
        let (documents, a, b) = try await apps(
            showing: [Self.workspace(first), Self.workspace(labeled)], theMachineRunsItsOwnApp: theMachineRunsItsOwnApp)
        a.live = [a.float(inTab: gone, workspace: labeled)]
        b.live = [b.float(inTab: gone, workspace: labeled)]

        await a.placeAppeared()
        await b.placeAppeared()
        #expect(a.adopted == [.itsWorkspace])
        #expect(b.adopted == [.itsWorkspace], "a terminal stayed unshown where its machine's own app did not decide")
        try await a.write()
        try await b.write()
        try await a.read()

        #expect(Self.tabsHoldingTheTerminal(in: documents.document) == [Self.reopened(gone)])
        #expect(documents.document?.workspaces.first { $0.key == labeled }?.tabs.count == 2)
        #expect(a.storedForm == documents.document)
        #expect(b.storedForm == documents.document)

        await a.placeAppeared()
        await b.placeAppeared()
        #expect(a.adopted.count == 1 && b.adopted.count == 1, "an app reopened the tab a second time")
    }

    @Test(arguments: [true, false])
    func aFloatWhoseTabIsGone_isReopenedByOneApp_whenTheOtherReadsItsWriteFirst(theMachineRunsItsOwnApp: Bool)
        async throws
    {
        let (gone, workspace) = (UUID(), UUID())
        let (documents, a, b) = try await apps(
            showing: [Self.workspace(workspace)], theMachineRunsItsOwnApp: theMachineRunsItsOwnApp)
        a.live = [a.float(inTab: gone, workspace: workspace)]
        b.live = [b.float(inTab: gone, workspace: workspace)]

        await b.placeAppeared()
        try await b.write()
        try await a.read()
        await a.placeAppeared()

        #expect(b.adopted == [.itsWorkspace])
        #expect(a.adopted.isEmpty, "an app reopened a tab the document already holds")
        #expect(Self.tabsHoldingTheTerminal(in: documents.document) == [Self.reopened(gone)])
        #expect(a.storedForm == documents.document)
    }

    @Test func everyAppPicksTheSameWorkspace_soOneThatDoesNotShowItWaitsForTheDocument() async throws {
        let (gone, first, second) = (UUID(), UUID(), UUID())
        let (documents, a, b) = try await apps(
            showing: [Self.workspace(first), Self.workspace(second)], theMachineRunsItsOwnApp: true)
        a.live = [a.float(inTab: gone, workspace: UUID())]
        b.live = [b.float(inTab: gone, workspace: UUID())]
        a.closedHere = [first]

        await a.placeAppeared()
        await b.placeAppeared()
        #expect(a.adopted.isEmpty, "an app opened the tab in a workspace another app would not pick, or in Recovered")
        try await b.write()
        try await a.read()

        #expect(Self.tabsHoldingTheTerminal(in: documents.document) == [Self.reopened(gone)])
        #expect(a.storedForm == documents.document)
        #expect(documents.document?.workspaces.first?.tabs.map(\.key).contains(Self.reopened(gone)) == true)
    }

    @Test(arguments: [true, false], [true, false])
    func aTabAnotherAppSavesLate_takesItsTerminalBack_soTheDocumentHoldsItOnce(
        theLateAppIsTheMachinesOwn: Bool, reopenedIsWrittenFirst: Bool
    ) async throws {
        let (late, workspace) = (UUID(), UUID())
        let (documents, a, b) = try await apps(
            showing: [Self.workspace(workspace)], theMachineRunsItsOwnApp: theLateAppIsTheMachinesOwn)
        a.shown = LayoutDocument(workspaces: [
            Self.workspace(workspace, tabs: a.shown.workspaces[0].tabs + [Self.tab(late, floating: a.address)])
        ])
        a.live = [a.float(inTab: late, workspace: workspace)]
        b.live = [b.float(inTab: late, workspace: workspace)]

        await a.placeAppeared()
        await b.placeAppeared()
        #expect(a.adopted.isEmpty)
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

        #expect(Self.tabsHoldingTheTerminal(in: documents.document) == [late], "the terminal shows in two tabs")
        let tabs = documents.document?.workspaces.flatMap(\.tabs).map(\.key) ?? []
        #expect(!tabs.contains(Self.reopened(late)), "the reopened tab outlived the tab it stood in for")
        #expect(a.storedForm == documents.document)
        #expect(b.storedForm == documents.document)
    }

    @Test(arguments: [true, false], [true, false])
    func aHelperAcrossMachines_returnsToItsLateTab_inEitherWriteOrder(
        reopenedIsWrittenFirst: Bool, theLateAppIsOnTheParentsMachine: Bool
    ) async throws {
        let (late, workspace) = (UUID(), UUID())
        let parentDocuments = FakeLayoutDocumentServer()
        let helperDocuments = FakeLayoutDocumentServer()
        let helperLayout = LayoutDocument(workspaces: [Self.workspace(UUID())])
        try parentDocuments.store(LayoutDocument(workspaces: [Self.workspace(workspace)]))
        try helperDocuments.store(helperLayout)
        let a = AttachedApp(
            on: parentDocuments, isTheMachinesOwn: theLateAppIsOnTheParentsMachine, helperDocuments: helperDocuments)
        let b = AttachedApp(
            on: parentDocuments, isTheMachinesOwn: !theLateAppIsOnTheParentsMachine, helperDocuments: helperDocuments)
        try await a.read()
        try await b.read()
        let helper = a.crossMachineFloat(inTab: late, workspace: workspace)
        a.shown = LayoutDocument(workspaces: [
            Self.workspace(workspace, tabs: a.shown.workspaces[0].tabs + [Self.tab(late, floating: helper.address)])
        ])
        a.live = [helper]
        b.live = [b.crossMachineFloat(inTab: late, workspace: workspace)]

        await a.placeAppeared()
        await b.placeAppeared()
        #expect(a.adopted.isEmpty)
        #expect(b.adopted == [.itsWorkspace])

        if reopenedIsWrittenFirst {
            try await b.write()
            #expect(
                Self.tabsHoldingTheTerminal(in: parentDocuments.document, at: "helper-core/t9") == [Self.reopened(late)]
            )
            try await a.read()
        } else {
            try await a.write()
            try await b.write()
        }
        try await b.read()
        try await a.read()

        #expect(helperDocuments.document == helperLayout, "the helper's document acquired a copy")
        #expect(Self.tabsHoldingTheTerminal(in: parentDocuments.document, at: "helper-core/t9") == [late])
        #expect(parentDocuments.document?.workspaces.first?.tabs.contains { $0.key == Self.reopened(late) } == false)
        #expect(a.storedForm == parentDocuments.document)
        #expect(b.storedForm == parentDocuments.document)
    }
}
