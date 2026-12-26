import ControlProtocol
import TabKit

@MainActor
struct ChildStakes {
    struct Pane {
        let window: WindowController
        let tab: TabID
        let pane: PaneHandle
    }

    static let empty = ChildStakes(running: [], cascaded: [], floats: [], closesWindow: false, otherWindows: [])

    let running: [Pane]
    let cascaded: [Pane]
    let floats: [(window: WindowController, title: String)]
    let closesWindow: Bool
    let otherWindows: [WindowController]

    var isRunning: Bool { !running.isEmpty || !floats.isEmpty }
    var hasCascaded: Bool { !cascaded.isEmpty }
    var floatTitles: [String] { floats.map(\.title) }
    var listings: [ListResult.Pane] { running.map { $0.window.listing(of: $0.pane, in: $0.tab) } }
    var names: [String] { names(of: running) + floatTitles }
    var cascadedNames: [String] { names(of: cascaded) }

    func names(outside window: WindowController) -> [String] {
        names(of: running.filter { $0.window !== window }) + floats.filter { $0.window !== window }.map(\.title)
    }

    func names(closingWindow window: WindowController?, or inside: [String]) -> [String] {
        guard let window else { return inside + names }
        return window.runningNamesInWindow() + names(outside: window)
    }

    func held(by window: WindowController) -> ChildStakes {
        ChildStakes(
            running: running.filter { $0.window === window },
            cascaded: cascaded.filter { $0.window === window },
            floats: floats.filter { $0.window === window },
            closesWindow: closesWindow, otherWindows: [])
    }

    func panePrompt(closing pane: PaneHandle?, in tab: TabID, lastPane: Bool, window: WindowController)
        -> ConfirmPrompt?
    {
        guard let workspace = window.workspace(of: tab) else { return nil }
        let closesWindow = lastPane && workspace.tabIDs.count == 1 && window.holdsOneWorkspace || self.closesWindow
        let paneIsBusy = pane?.surface?.isBusy == true
        let tabIsRunning = lastPane && window.controlCoordinator.isRunning(tab: tab)
        guard closesWindow || !otherWindows.isEmpty || paneIsBusy || isRunning || hasCascaded || tabIsRunning
        else { return nil }
        let program = paneIsBusy ? pane?.surface.flatMap(PaneCanvasController.runningProgram) : nil
        let subject: CloseWarning.Subject =
            closesWindow
            ? .lastPane(running: window.windowIsRunning)
            : (lastPane
                ? .tab(running: tabIsRunning)
                : .closing(pane, isBusy: paneIsBusy, program: program))
        let named = (closesWindow ? window.windowIsRunning : lastPane) ? [program].compactMap { $0 } : []
        let hidden = lastPane && pane == nil ? window.controlCoordinator.hiddenRunningNames(inTab: tab) : []
        let names = named + names(closingWindow: closesWindow ? window : nil, or: hidden)
        return CloseWarning.prompt(
            closing: subject, naming: names, alsoClosing: cascadedNames, closingOtherWindows: otherWindows.count)
    }

    func tabPrompt(closing id: TabID, window: WindowController) -> ConfirmPrompt? {
        guard let workspace = window.workspace(of: id) else { return nil }
        let closesWindow = workspace.tabIDs.count == 1 && window.holdsOneWorkspace || self.closesWindow
        let tabIsRunning = window.controlCoordinator.isRunning(tab: id)
        guard closesWindow || tabIsRunning || isRunning || hasCascaded || !otherWindows.isEmpty else { return nil }
        let subject: CloseWarning.Subject =
            closesWindow ? .lastTab(running: window.windowIsRunning) : .tab(running: tabIsRunning)
        let names = names(
            closingWindow: closesWindow ? window : nil, or: window.controlCoordinator.hiddenRunningNames(inTab: id))
        return CloseWarning.prompt(
            closing: subject, naming: names, alsoClosing: cascadedNames, closingOtherWindows: otherWindows.count)
    }

    // The window closes too when the kept tab's own panes close with a parent in one of these.
    func otherTabsPrompt(closing ids: [TabID], window: WindowController) -> ConfirmPrompt? {
        let running = window.controlCoordinator.runningTabNames(among: ids)
        guard !running.isEmpty || isRunning || hasCascaded || closesWindow || !otherWindows.isEmpty else { return nil }
        let subject: CloseWarning.Subject =
            closesWindow
            ? .otherTabsAndWindow(running: window.windowIsRunning) : .otherTabs(running: !running.isEmpty)
        return CloseWarning.prompt(
            closing: subject, naming: names(closingWindow: closesWindow ? window : nil, or: running),
            alsoClosing: cascadedNames, closingOtherWindows: otherWindows.count)
    }

    func workspacePrompt(closing workspace: WorkspaceController, window: WindowController) -> ConfirmPrompt? {
        let closesWindow = window.holdsOneWorkspace || self.closesWindow
        let workspaceIsRunning = window.controlCoordinator.isRunning(workspace: workspace)
        guard closesWindow || workspaceIsRunning || isRunning || hasCascaded || !otherWindows.isEmpty
        else { return nil }
        let subject: CloseWarning.Subject =
            closesWindow
            ? .lastWorkspace(running: window.windowIsRunning)
            : .workspace(workspace.name, running: workspaceIsRunning)
        let names = names(
            closingWindow: closesWindow ? window : nil,
            or: window.controlCoordinator.runningTabNames(among: workspace.tabIDs))
        return CloseWarning.prompt(
            closing: subject, naming: names, alsoClosing: cascadedNames, closingOtherWindows: otherWindows.count)
    }

    // Children close after their parent, wherever they are in any window, so the warning has to count them first.
    static func compute(
        windows: [WindowController], owner: WindowController, closing tabs: Set<FamilyStakes.Tab>, panes: Set<Int>,
        sparingWorkOf spared: Int?, leaving: Set<Int> = []
    ) -> ChildStakes {
        let byWindowID = Dictionary(uniqueKeysWithValues: windows.map { ($0.windowID, $0) })
        let allPanes = windows.flatMap { window in
            let terminals = window.workspaces.flatMap { workspace in
                workspace.tabIDs.flatMap { id in
                    window.controlCoordinator.panes(in: id, of: workspace.controller(id)).map {
                        Pane(window: window, tab: id, pane: $0)
                    }
                }
            }
            let pages = window.pages().map { Pane(window: window, tab: $0.tab, pane: $0.page) }
            return (terminals + pages).filter { !leaving.contains($0.pane.token) }
        }
        let byToken = Dictionary(allPanes.map { ($0.pane.token, $0) }) { first, _ in first }
        let stakes = FamilyStakes.compute(
            windows: windows.map { FamilyStakes.Window(id: $0.windowID, tabs: $0.allTabIDs) },
            owner: owner.windowID,
            panes: allPanes.map { entry in
                FamilyStakes.Pane(
                    window: entry.window.windowID, tab: entry.tab, token: entry.pane.token,
                    location: entry.pane.location, record: entry.pane.record,
                    isBusy: entry.pane.surface?.isBusy == true,
                    isVisible: isVisible(entry.pane, in: entry.window),
                    isPage: entry.pane.page != nil, runsAgent: entry.window.runsAgent(entry.pane))
            },
            closingTabs: tabs, closingPanes: panes, sparingWorkOf: spared)
        let otherWindows = stakes.otherEmptiedWindows.compactMap { byWindowID[$0] }
        let floats =
            stakes.cascadedTabs.flatMap { key in
                byWindowID[key.window].map { window in
                    let scratch = window.floats.scratch(in: key.tab)?.surface
                    return window.floats.runningTitles(scope: key.tab) { $0 !== scratch }.map { (window, $0) }
                } ?? []
            }
            + otherWindows.flatMap { window in
                window.floats.runningTitles(scope: nil).map { (window: window, title: $0) }
            }
        return ChildStakes(
            running: stakes.runningTokens.compactMap { byToken[$0] },
            cascaded: stakes.cascadedTokens.compactMap { byToken[$0] },
            floats: floats, closesWindow: stakes.closesOwnerWindow, otherWindows: otherWindows)
    }

    private static func isVisible(_ pane: PaneHandle, in window: WindowController) -> Bool {
        switch pane.location {
        case .tree, .drawer:
            return true
        case .float:
            guard let surface = pane.surface else { return true }
            if let shown = window.floats.shownPaneSurface, pane.surfaceID == shown { return true }
            return surface === window.floats.shownSurface
        case .scratch:
            return pane.surface.map { $0 === window.floats.shownSurface } ?? true
        }
    }

    private func names(of panes: [Pane]) -> [String] {
        panes.map(\.pane).map(CloseWarning.paneName)
    }
}
