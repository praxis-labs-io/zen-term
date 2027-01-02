import Foundation
import LayoutKit
import TabKit
import TerminalKit
import WorktreeKit
import ZenTermCore

/// One workspace's tabs, their controllers and their titles. It has no view: the window mounts a tab's own.
final class WorkspaceController {
    let id: WorkspaceID
    // `id` is minted per window, so two windows' workspaces can share one; the layout document needs a unique name.
    let key: UUID
    let isConfigured: Bool
    // Fixed, so a relaunch and every window find the one workspace that collects terminals nothing else places.
    static let recoveredKey = UUID(
        uuid: (0x5A, 0x45, 0x4E, 0x00, 0x52, 0x45, 0x43, 0x4F, 0x80, 0x56, 0x45, 0x52, 0x45, 0x44, 0x00, 0x01))
    static let recoveredName = "Recovered"
    var isRecovered: Bool { key == Self.recoveredKey }
    // Nil for a session: an unconfigured workspace nobody named reads as its active tab's folder, as the tab does.
    private let chosenName: String?
    var givenName: String { name(pinned: nil) }
    // Session-only: a rename never reaches the workspaces file, so the config title stays the identity Settings edits.
    var pinnedName: String?
    var name: String { name(pinned: pinnedName) }
    private func name(pinned: String?) -> String {
        let facts = WorkspaceFacts(
            pinned: pinned, given: chosenName, paneFolder: activeController?.paneFolder?.path, folder: folder.path)
        return workspaceName(facts: facts, home: HomeFolder.path)
    }
    let folder: URL
    let origin: WorktreeOrigin?
    // A rename keeps the id, so the workspace still finds its machine after one.
    let machineID: String?
    var isOnThisMac: Bool { machineID == nil }

    // A worktree removed on this Mac is not another machine's folder, even at the same path.
    func isClosedByRemoval(of path: URL, tabFolder: URL?) -> Bool {
        machineID == nil && (GitRepo.isInside(tabFolder, path) || GitRepo.isInside(origin?.path, path))
    }

    // This Mac's workspaces file names this Mac's folders, never another machine's at the same path.
    func isConfiguredHere(at path: URL) -> Bool {
        isConfigured && machineID == nil && folder.standardizedFileURL.path == path.standardizedFileURL.path
    }
    var isWorktreeRemoved = false
    var recipeWait: MachineRecipes.Wait?
    private var recipeReaders: [(pane: Int, reader: CheckedContinuation<Void, Never>)] = []
    // Another machine's entry in its workspaces file, once read, so a tab another Mac adds later takes its recipe.
    var machineConfig: Workspace?

    var removedWorktree: WorktreeOrigin? { isWorktreeRemoved ? origin : nil }
    // Another machine's worktree folder exists only there, so this Mac's missing copy never means it was removed.
    var worktreeOnThisMac: WorktreeOrigin? { isOnThisMac ? origin : nil }

    // Nil is the home folder of the workspace's machine.
    var newTabCWD: URL? {
        let configured = isConfigured ? removedWorktree?.relocating(folder) ?? folder : nil
        return ShellLaunch.newSessionCWD(focused: activeController?.sessionCWD, configured: configured)
    }

    func markWorktreeRemoved(among removed: Set<URL>) -> Bool {
        let isRemoved = worktreeOnThisMac.map { removed.contains($0.path) } ?? false
        guard isWorktreeRemoved != isRemoved else { return false }
        isWorktreeRemoved = isRemoved
        return true
    }

    private var tabs: TabList
    private var controllerByTab: [TabID: TabController] = [:]
    private var titleByTab: [TabID: String] = [:]

    init(
        id: WorkspaceID, isConfigured: Bool, name: String?, folder: URL, firstTab: TabID,
        origin: WorktreeOrigin? = nil, machineID: String? = nil, machineConfig: Workspace? = nil,
        key: UUID = UUID(),
        recipeWait: MachineRecipes.Wait? = nil
    ) {
        self.id = id
        self.key = key
        self.isConfigured = isConfigured
        self.chosenName = name
        self.folder = folder
        self.origin = origin
        self.machineID = machineID
        self.machineConfig = machineConfig
        self.recipeWait = recipeWait
        tabs = TabList(first: firstTab)
    }

    var tabIDs: [TabID] { tabs.order }

    /// Nil once `close` has taken the last tab, because `TabList.activeID` traps on an empty list.
    var activeID: TabID? { tabs.order.isEmpty ? nil : tabs.activeID }

    var activeController: TabController? { activeID.flatMap { controllerByTab[$0] } }

    var controllers: [TabController] { Array(controllerByTab.values) }

    var allSurfaces: [TerminalSurface] { controllerByTab.values.flatMap { $0.allSurfaces } }

    func controller(_ id: TabID) -> TabController? { controllerByTab[id] }

    func title(_ id: TabID) -> String? { titleByTab[id] }

    func setTitle(_ title: String?, for id: TabID) { titleByTab[id] = title }

    /// Appends `id` without activating it. Its controller arrives separately, once the caller has wired it.
    func append(_ id: TabID) { tabs.append(id) }

    /// Files the controller and seeds its title. A replaced tab keeps its id, so this also overwrites.
    func setController(_ controller: TabController, for id: TabID) {
        controllerByTab[id] = controller
        titleByTab[id] = controller.title
    }

    func select(_ id: TabID) { tabs.select(id) }

    @discardableResult
    func move(_ id: TabID, by delta: Int) -> Bool { tabs.move(id, by: delta) }

    // Tabs in the order of `keys`, by tab key. A tab `keys` does not name keeps its place after them.
    func arrange(_ keys: [UUID]) {
        var placed: [TabID] = []
        for key in keys {
            guard let id = tabs.order.first(where: { controllerByTab[$0]?.key == key }), !placed.contains(id),
                let at = tabs.order.firstIndex(of: id)
            else { continue }
            tabs.move(id, by: placed.count - at)
            placed.append(id)
        }
    }

    /// Returns false when that was the last tab, leaving the workspace empty for the caller to close.
    @discardableResult
    func close(_ id: TabID) -> Bool {
        let survived = tabs.close(id)
        controllerByTab[id] = nil
        titleByTab[id] = nil
        return survived
    }

    /// Takes `id` out with its controller still running, for another workspace to `receive`.
    func release(_ id: TabID) -> TabController? {
        guard let controller = controllerByTab[id] else { return nil }
        tabs.close(id)
        controllerByTab[id] = nil
        titleByTab[id] = nil
        controller.takeRecipe(nil, at: nil)
        controller.workspaceEnv = [:]
        return controller
    }

    /// Adds another workspace's tab at the end of the bar. The active tab stays active.
    func receive(_ controller: TabController, as id: TabID) {
        append(id)
        setController(controller, for: id)
    }

    var isRecordedInLayout: Bool { !tabIDs.isEmpty }

    func layout(address: (TerminalSurface) -> String?) -> LayoutDocument.Workspace {
        LayoutDocument.Workspace(
            key: key, folder: folder.standardizedFileURL.path, configured: isConfigured,
            name: chosenName, pinnedName: pinnedName,
            worktree: origin.map {
                LayoutDocument.Worktree(
                    parentTitle: $0.parent.title, parentFolder: $0.parent.path.standardizedFileURL.path, name: $0.name)
            },
            tabs: tabs.order.compactMap { controllerByTab[$0]?.layout(address: address) })
    }

    // A pane waits here inside its attach, so a read that fails, a closed pane or workspace, or a removed machine still
    // answers it.
    func recipeRead(pane token: Int) async {
        switch recipeWait {
        case .connect?, .reading?: await withCheckedContinuation { recipeReaders.append((token, $0)) }
        case .reconnect?, .unlisted?, nil: return
        }
    }

    func recipeReadEnded(panes: Set<Int>? = nil) {
        let ending = recipeReaders.filter { panes?.contains($0.pane) ?? true }
        recipeReaders.removeAll { panes?.contains($0.pane) ?? true }
        for waiting in ending { waiting.reader.resume() }
    }

    func shutdown(by closer: TerminalCloser, keepingPageImages: Bool = false) {
        recipeReadEnded()
        for controller in controllerByTab.values {
            controller.shutdown(by: closer, keepingPageImages: keepingPageImages)
        }
        controllerByTab.removeAll()
        titleByTab.removeAll()
    }
}
