import ControlProtocol
import Foundation
import Testing
import ZenTermTestSupport

@testable import zen

@Suite(.leakChecked)
struct MixedPaneRouteTests {
    private let server = MachineServer.resolve(environment: [:])

    @Test(arguments: [ControlAddress.Pane.name("fixture"), .token(41)])
    func starterReplyWins(pane: ControlAddress.Pane) async throws {
        let result = try await PageRoute.relayed(
            pane, ConnectionOptions.parse([]), find: { relay }, answer: { _ in .success(NoPayload()) })
        guard case .page = result else {
            Issue.record("Expected the starter's page reply.")
            return
        }
    }

    @Test(arguments: [ControlAddress.Pane.name("fixture"), .token(41)], [31, 32])
    func relayMissReachesOnlyTheCallersLocalPage(pane: ControlAddress.Pane, owner: Int) async throws {
        let result: PageRoute.PaneRelay<NoPayload> = try await PageRoute.relayed(
            pane, ConnectionOptions.parse([]), find: { relay },
            answer: { _ in .failure(ControlError(.notFound, "No matching page.")) })
        let fallback = try result.fallback(pane, local: { localPage(owner: owner) }, server: server)
        #expect((fallback.app != nil) == (owner == 31))
    }

    @Test(arguments: [ControlAddress.Pane.name("fixture"), .token(41)], [31, 32])
    func unreachableStarterReachesOnlyTheCallersLocalPage(pane: ControlAddress.Pane, owner: Int) async throws {
        let result: PageRoute.PaneRelay<NoPayload> = try await PageRoute.relayed(
            pane, ConnectionOptions.parse([]), find: { relay },
            answer: { _ throws(ZenFailure) in throw ZenFailure.noInstance("The starter is unavailable.") })
        let fallback = try result.fallback(pane, local: { localPage(owner: owner) }, server: server)
        #expect((fallback.app != nil) == (owner == 31))
    }

    @Test
    func explicitSocketBypassesRelay() async throws {
        let result: PageRoute.PaneRelay<NoPayload> = try await PageRoute.relayed(
            .token(41), ConnectionOptions.parse(["--socket", "/app.sock"]),
            find: {
                Issue.record("An explicit socket must not use the starter relay.")
                return nil
            }, answer: { _ in .success(NoPayload()) })
        let fallback = try result.fallback(.token(41), local: { localPage(owner: 32) }, server: server)
        #expect(fallback.app?.path == "/app.sock")
    }

    @Test
    func terminalAddressMatchingAnOwnedPageRemainsAmbiguous() throws {
        let result = PageRoute.PaneRelay<NoPayload>.localPage
        #expect(throws: ZenFailure.self) {
            try result.fallback(
                .name("fixture"), local: { localPage(owner: 31, terminalAddress: "fixture") }, server: server)
        }
    }

    @Test
    func terminalAddressMatchingAnotherCallersPageReachesServer() throws {
        let result = PageRoute.PaneRelay<NoPayload>.localPage
        let fallback = try result.fallback(
            .name("fixture"), local: { localPage(owner: 32, terminalAddress: "fixture") }, server: server)
        #expect(fallback.app == nil)
        #expect(fallback.server.endpoint == server.endpoint)
    }

    private var relay: AppRelay { AppRelay(server: server, terminal: "t1", core: "mac") }

    private func localPage(owner: Int, terminalAddress: String? = nil) -> ServerPaneVerbs {
        let app = ControlClient(path: "/app.sock", caller: ControlCaller(pane: 31))
        let page = ListResult.Pane(
            token: 41, drawer: nil, title: "", cwd: nil, busy: false, agent: nil, name: "fixture", parent: owner,
            kind: "page")
        let terminal = ListResult.Pane(
            token: 31, address: terminalAddress, drawer: nil, title: "", cwd: nil, busy: false, agent: nil)
        let tab = ViewResult.Tab(key: UUID(), id: "w1.t1", title: "", active: true, panes: [page, terminal])
        let workspace = ViewResult.Workspace(
            key: UUID(), title: "", folder: "/", machine: nil, configured: false, worktree: nil, active: true,
            tabs: [tab])
        let view = ViewResult(windows: [ViewResult.Window(id: "w1", key: true, workspaces: [workspace])])
        return ServerPaneVerbs(server: server, app: app, shown: view)
    }
}
