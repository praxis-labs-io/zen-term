import AppKit
import TabKit
import TerminalKit
import Testing
import WorktreeKit
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

// Where a new tab or pane starts: the one rule both chords read, and a split that always takes the focused folder.
@Suite(.leakChecked, .serialized, .scopedAppConfig)
@MainActor
final class NewSessionCWDTests {
    private let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("zt-new-session-cwd-\(UUID().uuidString)", isDirectory: true)

    private func startTabs(inWorkspace: Bool, inheriting: Bool) {
        var config = GeneralConfig.builtIn
        config.tabStartsInWorkspace = inWorkspace
        config.tabInheritCwd = inheriting
        AppConfig.state.general = config
    }

    @Test func newSessionCWD_isHomeByDefault_andTheFocusedFolderWhenInherited() {
        #expect(ShellLaunch.newSessionCWD(focused: root) == nil, "home by default, whatever is focused")

        startTabs(inWorkspace: true, inheriting: true)
        #expect(ShellLaunch.newSessionCWD(focused: root) == root)
        #expect(ShellLaunch.newSessionCWD(focused: nil) == nil, "an unresolvable pane still means home")
    }

    private func workspace(
        configured: Bool, origin: WorktreeOrigin? = nil, on machine: String? = nil
    ) -> WorkspaceController {
        WorkspaceController(
            id: WorkspaceID(raw: 1), isConfigured: configured, name: nil, folder: root, firstTab: TabID(1),
            origin: origin, machineID: machine)
    }

    @Test func aNewTabStartsInAConfiguredWorkspacesFolder_onAnyMachine() {
        #expect(workspace(configured: true).newTabCWD == root)
        #expect(workspace(configured: true, on: "air").newTabCWD == root)
        #expect(workspace(configured: false).newTabCWD == nil, "home")
        #expect(workspace(configured: false, on: "air").newTabCWD == nil, "that machine's home")
    }

    @Test func aNewTabInAConfiguredWorktreeStartsInIt_andInItsParentOnceRemoved() {
        let parent = Workspace(title: "repo", path: URL(fileURLWithPath: "/repo"), tabs: [], env: [:])
        let worktree = Worktree(path: root, branch: "one", head: "0000000", isLocked: false)
        let workspace = workspace(configured: true, origin: WorktreeOrigin(parent: parent, worktree: worktree))
        #expect(workspace.newTabCWD == root)

        #expect(workspace.markWorktreeRemoved(among: [root.standardizedFileURL]))
        #expect(workspace.newTabCWD == parent.path)
    }

    @Test func aConfiguredWorkspacesFolderComesFirst_andTheStartDirectoryDecidesTheRest() {
        let folder = URL(fileURLWithPath: "/repo")
        startTabs(inWorkspace: true, inheriting: true)

        #expect(ShellLaunch.newSessionCWD(focused: root, configured: folder) == folder)
        #expect(ShellLaunch.newSessionCWD(focused: root, configured: nil) == root)
    }

    @Test func withTheWorkspaceFolderOff_theStartDirectoryDecidesInAConfiguredWorkspaceToo() {
        let folder = URL(fileURLWithPath: "/repo")
        startTabs(inWorkspace: false, inheriting: true)
        #expect(ShellLaunch.newSessionCWD(focused: root, configured: folder) == root)
        #expect(ShellLaunch.newSessionCWD(focused: nil, configured: folder) == nil, "home, as before")

        startTabs(inWorkspace: false, inheriting: false)
        #expect(ShellLaunch.newSessionCWD(focused: root, configured: folder) == nil, "home")
    }

    @Test func aSplitStartsInTheFocusedPanesFolder_evenWhenNewTabsStartAtHome() throws {
        var spawned: [RecordingSurface] = []
        let tab = TabController(
            initialCWD: nil,
            makeSurface: {
                let surface = RecordingSurface()
                spawned.append(surface)
                return surface
            },
            startSurface: startSurfaceNow)
        defer { tab.shutdown(by: .agent) }
        tab.view.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        tab.start()
        tab.view.layoutSubtreeIfNeeded()
        try #require(spawned.first).currentDirectory = root

        tab.split(.vertical)

        #expect(spawned.count == 2)
        #expect(spawned.last?.lastConfig?.workingDirectory == root)
    }
}
