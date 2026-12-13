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
        private let slot: LayoutSyncSlot
        private let machine: String?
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
            settling: { [unowned self] asked in
                guard asked == machine else { return .unknown }
                return shown == written ? .settled(shown) : .catchingUp
            }, clock: clock, list: { @MainActor [unowned self] _ in live }, core: { _ in "app-core" })

        init(on documents: FakeLayoutDocumentServer, isTheMachinesOwn: Bool) {
            slot = documents.slot()
            machine = isTheMachinesOwn ? nil : OrphanPlacerSharedMachineTests.machineID
            guard !isTheMachinesOwn else { return }
            server.machinesChanged(
                [ServerMachine(id: OrphanPlacerSharedMachineTests.machineID, name: "box", state: "connected")], at: 0)
        }

        // The terminal as this app's server names it, where the document holds it as its own machine names it.
        var address: String { (machine == nil ? "" : "box/") + OrphanPlacerSharedMachineTests.terminal }

        func float(inTab tab: UUID, workspace: UUID?) -> LiveTerminal {
            let labels = ServerLabel.forPane(tab: tab, workspace: workspace)
            return LiveTerminal(address: address, cwd: "/", labels: labels.merging([ServerLabel.place: "float"]) { $1 })
        }

        func write() async throws {
            try await slot.save(renaming(shown, from: address, to: OrphanPlacerSharedMachineTests.terminal))
            showStored()
        }

        // A change of this app's not yet written is written instead, merged onto what the read found, as the app does.
        func read() async throws {
            _ = try await slot.refresh()
            guard shown == written else { return try await write() }
            showStored()
        }

        // Two passes, the second once another app has had time to record a new tab.
        func placeAppeared() async {
            for wait in [0, LayoutRecorder.longestWait] {
                clock.advance(by: wait)
                placer.placeAppeared()
                await waitUntil("the placement pass to finish", timeout: .seconds(5)) { [placer] in !placer.isPlacing }
            }
        }

        var storedForm: LayoutDocument {
            renaming(shown, from: address, to: OrphanPlacerSharedMachineTests.terminal)
        }

        private func showStored() {
            let stored = slot.stored ?? LayoutDocument(workspaces: [])
            slot.shown(stored)
            shown = renaming(stored, from: OrphanPlacerSharedMachineTests.terminal, to: address)
            written = shown
        }

        private func renaming(_ document: LayoutDocument, from: String, to: String) -> LayoutDocument {
            LayoutDocument(
                workspaces: document.workspaces.map { workspace in
                    var workspace = workspace
                    workspace.tabs = workspace.tabs.map { tab in
                        tab.mapTerminals { pane in
                            var pane = pane
                            if pane.terminal == from { pane.terminal = to }
                            return pane
                        }
                    }
                    return workspace
                }, core: document.core)
        }

        func awaitsReattach(to address: String) -> Bool {
            shown.workspaces.contains { $0.tabs.contains { $0.terminals.contains { $0.terminal == address } } }
        }

        func adopt(_ orphan: LayoutRestore.Orphan, into placement: OrphanPlacement) -> Bool {
            guard orphan.machineID == machine, let key = orphan.tab else { return false }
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

    private static func tabsHoldingTheTerminal(in document: LayoutDocument?) -> [UUID] {
        (document?.workspaces ?? []).flatMap(\.tabs).flatMap { tab in
            tab.terminals.filter { $0.terminal == terminal }.map { _ in tab.key }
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

    @Test(arguments: [true, false])
    func reopensRacingAcrossWorkspaceVersions_keepOneTab(firstWriterUsesFallback: Bool) async throws {
        let (gone, fallback, labeled) = (UUID(), UUID(), UUID())
        let (documents, a, b) = try await apps(showing: [Self.workspace(fallback)], theMachineRunsItsOwnApp: false)
        a.live = [a.float(inTab: gone, workspace: labeled)]
        b.live = [b.float(inTab: gone, workspace: labeled)]
        await a.placeAppeared()
        try documents.store(LayoutDocument(workspaces: b.shown.workspaces + [Self.workspace(labeled)]))
        try await b.read()
        await b.placeAppeared()

        let key = Self.reopened(gone)
        #expect(a.shown.workspaces.first { $0.tabs.contains { $0.key == key } }?.key == fallback)
        #expect(b.shown.workspaces.first { $0.tabs.contains { $0.key == key } }?.key == labeled)
        let (first, second) = firstWriterUsesFallback ? (a, b) : (b, a)
        try await first.write()
        try await second.write()
        try await first.read()

        #expect(Self.tabsHoldingTheTerminal(in: documents.document) == [key])
        let holders = documents.document?.workspaces.filter { $0.tabs.contains { $0.key == key } }
        #expect(holders?.map(\.key) == [firstWriterUsesFallback ? fallback : labeled])
        #expect(a.storedForm == documents.document)
        #expect(b.storedForm == documents.document)
    }

    @Test(arguments: [true, false], [true, false])
    func reopensRacingWithDifferentPanes_keepBothCaptures(firstWriterHasThePage: Bool, pagesShareToken: Bool)
        async throws
    {
        let (gone, workspace) = (UUID(), UUID())
        let (documents, a, b) = try await apps(showing: [Self.workspace(workspace)], theMachineRunsItsOwnApp: false)
        a.live = [a.float(inTab: gone, workspace: workspace)]
        b.live = [b.float(inTab: gone, workspace: workspace)]
        await a.placeAppeared()
        await b.placeAppeared()
        var aWorkspace = try #require(a.shown.workspaces.first)
        var bWorkspace = try #require(b.shown.workspaces.first)
        let key = Self.reopened(gone)
        let index = try #require(aWorkspace.tabs.firstIndex { $0.key == key })
        let page = LayoutDocument.Page(url: "https://example.com", token: 1201, sessionState: Data([1]))
        let otherPage = LayoutDocument.Page(url: "https://example.org", token: 1201, sessionState: Data([2]))
        aWorkspace.tabs[index].panes = .split(
            axis: .vertical, ratio: 0.5, a: aWorkspace.tabs[index].panes, b: .leaf(.init(cwd: nil, page: page)))
        let terminal = LayoutDocument.Pane.leaf(.init(cwd: "/", terminal: "t10"))
        let otherPane =
            pagesShareToken
            ? LayoutDocument.Pane.split(
                axis: .vertical, ratio: 0.5, a: terminal, b: .leaf(.init(cwd: nil, page: otherPage)))
            : terminal
        bWorkspace.tabs[index].panes = .split(
            axis: .horizontal, ratio: 0.5, a: bWorkspace.tabs[index].panes,
            b: otherPane)
        a.shown = LayoutDocument(workspaces: [aWorkspace])
        b.shown = LayoutDocument(workspaces: [bWorkspace])

        let (first, second) = firstWriterHasThePage ? (a, b) : (b, a)
        try await first.write()
        try await second.write()
        try await first.read()

        let tabs = documents.document?.workspaces.flatMap(\.tabs).filter { $0.key == key } ?? []
        let tab = try #require(tabs.count == 1 ? tabs.first : nil)
        #expect(tab.panes.terminals.compactMap(\.terminal).sorted() == [Self.terminal, "t10"].sorted())
        let pages = tab.panes.terminals.compactMap(\.page).sorted { $0.url < $1.url }
        #expect(pages.map(\.url) == (pagesShareToken ? [page.url, otherPage.url] : [page.url]))
        let states = pagesShareToken ? [page.sessionState, otherPage.sessionState] : [page.sessionState]
        #expect(pages.map(\.sessionState) == states)
        #expect(pages.map(\.token) == (pagesShareToken ? [nil, nil] : [page.token]))
        #expect(a.storedForm == documents.document)
        #expect(b.storedForm == documents.document)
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
}
