import AppKit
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
        window.handle(.newTab)
        await expectPanes(2, labeled: source)

        window.workspacesCoordinator.moveTab(tab, to: target.id, following: true)

        await expectPanes(2, labeled: target)
        window.handle(.splitVertical)
        await expectPanes(3, labeled: target)
    }

    @Test func aPaneMovedIntoScratchCarriesItsToolLabel_andLosesItOnTheWayOut() async throws {
        let window = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), initialCWD: root.scratch,
            terminalServer: terminalServer())
        window.mountAndStart()
        defer {
            window.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            AttentionCenter.shared.forget(windowID: window.windowID)
        }
        let workspace = window.workspaces[0]
        window.handle(.splitVertical)
        await expectPanes(2, labeled: workspace)

        window.handle(.movePaneToScratch)
        await expectScratchTerminals(1)

        window.handle(.movePaneToScratch)
        await expectScratchTerminals(0)
        await expectPanes(2, labeled: workspace)
    }

    private func expectScratchTerminals(_ count: Int) async {
        await waitUntil("\(count) terminals labeled as Scratch", timeout: Self.serverTimeout) {
            let terminals = try? await self.connection.terminals()
            return terminals?.filter { $0.labels[ServerLabel.tool] == ServerLabel.scratchTool }.count == count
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
