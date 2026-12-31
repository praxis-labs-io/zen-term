import AppKit
import ControlProtocol
import ServerTestSupport
import TabKit
import TerminalKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ServerKit
@testable import ZenTerm

@MainActor
@Suite(.leakChecked, .serialized, ServedSurfaceSuite.prerequisites, .testServer)
final class MovedTabLabelTests: ServedSurfaceSuite {
    @Test func aMovedTabsTerminalsAndItsNextPaneCarryTheWorkspaceHoldingIt() async throws {
        let window = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), initialCWD: root.scratch,
            terminalServer: terminalServer())
        window.mountAndStart()
        defer {
            window.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            AttentionCenter.shared.forget(windowID: window.windowID)
        }
        let source = window.workspaces[0]
        window.workspacesCoordinator.openWorkspace(Workspace(title: "api", path: root.scratch, tabs: [], env: [:]))
        let target = try #require(window.workspaces.first { $0.id != source.id })
        let tab = try #require(source.activeID)
        window.activateWorkspace(source.id)
        window.handle(.command(.newTab))
        await expectPanes(2, labeled: source)

        window.workspacesCoordinator.moveTab(tab, to: target.id, following: true)

        await expectPanes(2, labeled: target)
        window.handle(.command(.splitVertical))
        await expectPanes(3, labeled: target)
    }

    @Test func aServedFloatDocksThroughPaneDock_andScratchMoveRelabelsOnTheServer() async throws {
        let server = terminalServer()
        let window = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 700), initialCWD: root.scratch,
            terminalServer: server)
        window.mountAndStart()
        defer {
            window.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            AttentionCenter.shared.forget(windowID: window.windowID)
        }
        let tab = try #require(window.activeWorkspace.activeID)
        let controller = try #require(window.controller(tab))
        let parent = try #require(controller.paneHandles.first?.token)
        let floatToken = try #require(window.openFloatPane(in: tab, running: nil, cwd: nil))
        controller.updateRecord(pane: floatToken) { $0.parent = parent }
        let floatSurface = try #require(window.pane(token: floatToken)?.pane.surface)
        await waitUntil("the float terminal to launch on the server", timeout: Self.serverTimeout) {
            server.address(of: floatSurface) != nil
        }
        let floatAddress = try #require(server.address(of: floatSurface))

        let reply: ControlReply = await withCheckedContinuation { continuation in
            ControlResponder(
                windows: { [window] }, keyWindow: { window }, terminalAddress: { server.address(of: $0) }
            ).respond(
                to: ControlRequest(id: 1, cmd: .paneDock, args: ControlArgs(pane: .token(floatToken)))
            ) { continuation.resume(returning: $0) }
        }

        let bounds = try #require(try reply.get() as? PaneBoundsResult)
        #expect(bounds.pane == floatToken)
        #expect(bounds.address == floatAddress)
        #expect(window.pane(token: floatToken)?.pane.location == .tree)
        await waitUntil("the outlive-parent label to reach the server", timeout: Self.serverTimeout) {
            guard let terminal = try? await self.connection.terminal(floatAddress) else { return false }
            return terminal.endsWithParent == false && terminal.labels[ServerLabel.outlivesParent] == "true"
        }

        #expect(
            try window.workspacesCoordinator.movePane(floatToken, to: .scratch(of: tab), following: true).get() == tab)
        await waitUntil("the Scratch tool label to reach the server", timeout: Self.serverTimeout) {
            guard let terminal = try? await self.connection.terminal(floatAddress) else { return false }
            return terminal.labels[ServerLabel.tool] == ServerLabel.scratchTool
        }

        #expect(try window.workspacesCoordinator.movePane(floatToken, to: .tab(tab), following: true).get() == tab)
        await waitUntil("the Scratch tool label to clear on the server", timeout: Self.serverTimeout) {
            guard let terminal = try? await self.connection.terminal(floatAddress) else { return false }
            return terminal.labels[ServerLabel.tool] == nil
        }
    }

    private func expectPanes(_ count: Int, labeled workspace: WorkspaceController) async {
        let key = workspace.key.uuidString
        await waitUntil("\(count) terminals labeled with \(workspace.name)", timeout: Self.serverTimeout) {
            let terminals = try? await self.connection.terminals()
            return terminals?.filter { $0.isLive && $0.labels[ServerLabel.workspace] == key }.count == count
        }
    }
}
