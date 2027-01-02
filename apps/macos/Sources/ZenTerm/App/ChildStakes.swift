import ControlProtocol
import TabKit
import ZenTermCore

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
    var floatTitles: [String] { floats.map(\.title) }
    var listings: [ListResult.Pane] { running.map { $0.window.listing(of: $0.pane, in: $0.tab) } }
    var names: [String] { names(of: running) + floatTitles }
    var cascadedNames: [String] { names(of: cascaded) }

    func stakes(isRunning closingIsRunning: Bool) -> CloseStakes {
        CloseStakes(
            closesWindow: closesWindow, closesOtherWindows: UInt32(otherWindows.count),
            isRunning: closingIsRunning || isRunning)
    }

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
        guard window.workspace(of: tab) != nil else { return nil }
        let isBusy = pane?.surface?.isBusy == true
        let control = window.controlCoordinator
        return prompt(
            closing: .pane(
                place: pane?.location.familyPlace ?? .tree, program: isBusy ? pane?.surface?.programInFront : nil,
                isLast: lastPane),
            isRunning: lastPane ? control.isRunning(tab: tab) : isBusy, in: window,
            naming: lastPane && pane == nil ? control.hiddenRunningNames(inTab: tab) : [])
    }

    func tabPrompt(closing id: TabID, window: WindowController) -> ConfirmPrompt? {
        guard window.workspace(of: id) != nil else { return nil }
        let control = window.controlCoordinator
        return prompt(
            closing: .tab, isRunning: control.isRunning(tab: id), in: window,
            naming: control.hiddenRunningNames(inTab: id))
    }

    // The window closes too when the kept tab's own panes close with a parent in one of these.
    func otherTabsPrompt(closing ids: [TabID], window: WindowController) -> ConfirmPrompt? {
        let running = window.controlCoordinator.runningTabNames(among: ids)
        return prompt(closing: .otherTabs, isRunning: !running.isEmpty, in: window, naming: running)
    }

    func workspacePrompt(closing workspace: WorkspaceController, window: WindowController) -> ConfirmPrompt? {
        let control = window.controlCoordinator
        return prompt(
            closing: .workspace(name: workspace.name), isRunning: control.isRunning(workspace: workspace), in: window,
            naming: control.runningTabNames(among: workspace.tabIDs))
    }

    func windowPrompt(closing window: WindowController) -> ConfirmPrompt? {
        prompt(closing: .window, isRunning: window.windowIsRunning, in: window, naming: [])
    }

    private func prompt(
        closing: Closing, isRunning: Bool, in window: WindowController, naming inside: [String]
    ) -> ConfirmPrompt? {
        let closesWindow = closing == .window || self.closesWindow
        let names = names(closingWindow: closesWindow ? window : nil, or: inside)
        return CloseWarning.prompt(
            for: CloseFacts(
                closing: closing, isRunning: isRunning, closesWindow: closesWindow,
                windowIsRunning: window.windowIsRunning,
                stops: names, alsoCloses: cascadedNames, otherWindows: UInt32(otherWindows.count)))
    }

    // Children close after their parent, wherever they are in any window, so the warning has to count them first.
    static func compute(
        windows: [WindowController], owner: WindowController, closing tabs: Set<FamilyTab>, panes: Set<Int>,
        sparingWorkOf spared: Int?, leaving: Set<Int> = []
    ) -> ChildStakes {
        let byWindowID = Dictionary(uniqueKeysWithValues: windows.map { (Int64($0.windowID), $0) })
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
        let byToken = Dictionary(allPanes.map { (Int64($0.pane.token), $0) }) { first, _ in first }
        let stakes = familyStakes(
            windows: windows.map { FamilyWindow(id: Int64($0.windowID), tabs: $0.allTabIDs.map { Int64($0.raw) }) },
            owner: Int64(owner.windowID), panes: allPanes.map(familyPane), closingTabs: Array(tabs),
            closingPanes: panes.map(Int64.init), sparingWorkOf: spared.map(Int64.init))
        let otherWindows = stakes.otherEmptiedWindows.compactMap { byWindowID[$0] }
        let floats =
            stakes.cascadedTabs.flatMap { key in
                byWindowID[key.window].map { window in
                    let tab = TabID(Int(key.tab))
                    let scratch = window.floats.scratch(in: tab)?.surface
                    return window.floats.runningTitles(scope: tab) { $0 !== scratch }.map { (window, $0) }
                } ?? []
            }
            + otherWindows.flatMap { window in
                window.floats.runningTitles(scope: nil).map { (window: window, title: $0) }
            }
        return ChildStakes(
            running: stakes.running.compactMap { byToken[$0] }, cascaded: stakes.cascaded.compactMap { byToken[$0] },
            floats: floats, closesWindow: stakes.closesOwnerWindow, otherWindows: otherWindows)
    }

    private static func familyPane(_ entry: Pane) -> FamilyPane {
        let (window, pane) = (entry.window, entry.pane)
        return FamilyPane(
            id: Int64(pane.token), window: Int64(window.windowID), tab: Int64(entry.tab.raw),
            place: pane.location.familyPlace, parent: pane.record.parent.map(Int64.init),
            outlivesParent: pane.record.outlivesParent || pane.record.parentUnconfirmed,
            isBusy: pane.surface?.isBusy == true, isVisible: isVisible(pane, in: window), isPage: pane.page != nil,
            runsAgent: window.runsAgent(pane))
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
