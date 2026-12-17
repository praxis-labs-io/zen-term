import AppKit
import LayoutKit
import PageKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked, .serialized, .scopedMotion)
@MainActor
final class SyncedPageTests {
    private final class Server {
        var json: Data?
        var version: UInt64 = 0
        var writes = 0

        func page() throws -> LayoutDocument.Page? {
            try json.map(LayoutDocument.decode)?.workspaces.first?.tabs.first?.terminals.lazy.compactMap(\.page).first
        }

        var documents: LayoutSync.Documents {
            LayoutSync.Documents(
                read: { _ in StoredDocument(json: self.json, version: self.version) },
                write: { _, json, version in
                    guard version == self.version else {
                        throw DocumentConflict(name: LayoutDocument.name, machine: nil)
                    }
                    self.json = json
                    self.version += 1
                    self.writes += 1
                    return self.version
                })
        }
    }

    // One Mac's window on the workspace, with its own sync to the server both share.
    private final class Mac {
        let mounted: MountedTab
        let clock = ManualClock()
        private let server: Server
        private(set) var sync: LayoutSync!

        var tab: TabController { mounted.tab }
        var page: PageSurface? { tab.pageHandles.first?.page }
        var shownURL: String? { page?.savedAddress?.absoluteString }

        init(workspace: UUID, tab key: UUID, server: Server) {
            mounted = MountedTab(key: key)
            self.server = server
            let mounted = mounted
            let address: (TerminalSurface) -> String? = { surface in
                mounted.spawned.first === surface ? "t1" : nil
            }
            sync = LayoutSync(
                documents: server.documents, restored: [:], clock: clock,
                capture: { _ in
                    LayoutDocument(workspaces: [
                        LayoutDocument.Workspace(
                            key: workspace, folder: "/tmp", configured: false, name: nil, pinnedName: nil,
                            worktree: nil, tabs: [mounted.tab.layout(address: address)])
                    ])
                },
                apply: { _, document in
                    {
                        guard let tab = document.workspaces.first?.tabs.first else { return }
                        mounted.tab.apply(
                            tab, floatArea: NSSize(width: 900, height: 600), address: address, detach: { _ in },
                            reattaching: { $0 }, adopting: { $0 })
                        mounted.settle()
                    }
                },
                keepCopy: { _ in })
            tab.onLayoutChanged = { [weak self] in self?.sync.layoutChanged() }
        }

        func write() async {
            sync.layoutChanged()
            clock.advance(by: LayoutRecorder.settleDelay)
            await sync.pendingWrite?.value
        }

        func hear() async {
            await sync.documentChanged(
                DocumentChange(name: LayoutDocument.name, machine: nil, version: server.version))?.value
        }
    }

    enum Place: CaseIterable { case drawer, split }

    private let server = Server()
    private let studio: Mac
    private let air: Mac

    init() {
        let (workspace, tab) = (UUID(), UUID())
        studio = Mac(workspace: workspace, tab: tab, server: server)
        air = Mac(workspace: workspace, tab: tab, server: server)
    }

    isolated deinit {
        air.mounted.shutdown()
        studio.mounted.shutdown()
    }

    private static let first = "http://localhost:1/first"
    private static let second = "http://localhost:1/second"
    private static let byHand = "http://localhost:1/by-hand"

    // Both tabs live in one process, so the studio's route gives up its token for the air's page to take.
    private func showPageOnBoth(in place: Place) async throws {
        await settle()
        let launch = PageLaunch(address: Self.first, record: PaneRecord(name: "spec", parent: 5), agentID: "server/t5")
        let token: Int
        switch place {
        case .drawer: token = studio.tab.openDrawerPage(launch, at: .right, cwd: nil)
        case .split:
            let anchor = try #require(studio.tab.paneHandles.first?.token)
            token = try #require(studio.tab.openPage(launch, beside: anchor, toward: .right, cwd: nil))
        }
        NavRegistry.shared.unregister(token: token)
        await settle()
        try #require(air.tab.pageHandles.map(\.token) == [token])
        try #require(air.shownURL == Self.first)
    }

    private func settle() async {
        for _ in 0..<3 {
            await studio.write()
            await air.hear()
            await air.write()
            await studio.hear()
        }
    }

    private func agentNavigates(_ mac: Mac, to address: String) throws {
        let url = try #require(URL(string: address))
        try #require(mac.page).load(PageAgentNavigation(url: url))
    }

    @Test(arguments: Place.allCases)
    func anAgentsNavigationMovesThePageOnTheOtherMac_andTheTwoThenRest(_ place: Place) async throws {
        try await showPageOnBoth(in: place)
        let copy = try #require(air.page)

        try agentNavigates(studio, to: Self.second)
        await settle()

        #expect(air.shownURL == Self.second)
        #expect(studio.shownURL == Self.second)
        #expect(air.page === copy, "the page was replaced, which loses its history")
        let navigation = try #require(try server.page()?.agentNavigation)
        #expect(air.page?.agentNavigation?.id == navigation.id)
        #expect(studio.page?.agentNavigation?.id == navigation.id)

        let writes = server.writes
        await settle()
        #expect(server.writes == writes, "the two Macs kept answering each other")
    }

    @Test(arguments: Place.allCases)
    func browsingByHandOnOneMacLeavesTheOthersPageAlone(_ place: Place) async throws {
        try await showPageOnBoth(in: place)
        try agentNavigates(studio, to: Self.second)
        await settle()

        try #require(studio.page).load(Self.byHand)
        await settle()
        #expect(try server.page()?.url == Self.byHand, "the document never carried the browsing")
        #expect(air.shownURL == Self.second)

        try #require(air.page).load(Self.first)
        await settle()
        #expect(studio.shownURL == Self.byHand)
    }

    @Test func anAgentSendingTheSameAddressAgainBringsBackAPageBrowsedAwayFrom() async throws {
        try await showPageOnBoth(in: .drawer)
        try agentNavigates(studio, to: Self.second)
        await settle()
        try #require(air.page).load(Self.byHand)
        await settle()

        try agentNavigates(studio, to: Self.second)
        await settle()

        #expect(air.shownURL == Self.second)
    }

    @Test func browsingNotYetWrittenHereNeverUndoesAnAgentsNavigationFromTheOtherMac() async throws {
        try await showPageOnBoth(in: .drawer)
        try #require(air.page).load(Self.byHand)
        try agentNavigates(studio, to: Self.second)

        await studio.write()
        await air.write()
        await settle()

        #expect(studio.shownURL == Self.second)
        #expect(air.shownURL == Self.second)
    }

    @Test func agentsNavigatingOnBothMacsAtOnceEndOnOneAddress() async throws {
        try await showPageOnBoth(in: .drawer)
        try agentNavigates(studio, to: Self.first)
        try agentNavigates(air, to: Self.second)

        await settle()

        #expect(studio.shownURL == Self.second)
        #expect(air.shownURL == Self.second)
        let writes = server.writes
        await settle()
        #expect(server.writes == writes)
    }

    @Test func openingOverADrawerPageMovesTheOtherMacsPage_withItsNewName() async throws {
        try await showPageOnBoth(in: .drawer)
        let token = try #require(air.tab.pageHandles.first?.token)

        _ = studio.tab.openDrawerPage(
            PageLaunch(address: Self.second, record: PaneRecord(name: "notes", parent: 5), agentID: "server/t5"),
            at: .right, cwd: nil)
        await settle()

        #expect(air.shownURL == Self.second)
        #expect(air.tab.pageHandles.first?.token == token)
        #expect(air.tab.pageHandles.first?.record.name == "notes")
    }

    @Test func anotherAgentsPageOverAnOpenDrawerPageKeepsTheDrawerOpenOnTheOtherMac() async throws {
        try await showPageOnBoth(in: .drawer)
        air.tab.toggleDrawer(.right)
        try #require(air.tab.layoutView { _ in nil }.rightDrawerOpen)

        let token = studio.tab.openDrawerPage(
            PageLaunch(address: Self.second, record: PaneRecord(parent: 6), agentID: "server/t6"), at: .right, cwd: nil)
        NavRegistry.shared.unregister(token: token)
        await settle()

        #expect(air.shownURL == Self.second)
        #expect(air.tab.layoutView { _ in nil }.rightDrawerOpen)
    }

    @Test func aDocumentAnOlderAppWroteMovesNoPage() async throws {
        try await showPageOnBoth(in: .drawer)
        try agentNavigates(studio, to: Self.second)
        await settle()

        let document = try LayoutDocument.decode(try #require(server.json))
        server.json = try document.mappingTerminals(core: document.core) { terminal in
            var terminal = terminal
            terminal.page = terminal.page.map {
                LayoutDocument.Page(url: Self.byHand, token: $0.token, agentID: $0.agentID)
            }
            return terminal
        }.encoded()
        server.version += 1
        await air.hear()
        await studio.hear()

        #expect(air.shownURL == Self.second)
        #expect(studio.shownURL == Self.second)
        try agentNavigates(studio, to: Self.first)
        await settle()
        #expect(air.shownURL == Self.first)
    }
}
