import ControlProtocol
import TabKit

@MainActor
struct ChildStakes {
    struct Tab: Hashable {
        let window: ObjectIdentifier
        let tab: TabID
    }

    struct Pane {
        let window: WindowController
        let tab: TabID
        let pane: PaneHandle

        var key: Tab { Tab(window: ObjectIdentifier(window), tab: tab) }
    }

    let running: [Pane]
    let floats: [(window: WindowController, title: String)]
    let closesWindow: Bool
    let otherWindows: [WindowController]

    var isRunning: Bool { !running.isEmpty || !floats.isEmpty }
    var floatTitles: [String] { floats.map(\.title) }
    var listings: [ListResult.Pane] { running.map { $0.window.listing(of: $0.pane, in: $0.tab) } }
    var names: [String] { names(of: running) + floatTitles }

    func names(outside window: WindowController) -> [String] {
        names(of: running.filter { $0.window !== window }) + floats.filter { $0.window !== window }.map(\.title)
    }

    func names(closingWindow window: WindowController?, or inside: [String]) -> [String] {
        guard let window else { return inside + names }
        return window.runningNamesInWindow() + names(outside: window)
    }

    func held(by window: WindowController) -> ChildStakes {
        ChildStakes(
            running: running.filter { $0.window === window }, floats: floats.filter { $0.window === window },
            closesWindow: closesWindow, otherWindows: [])
    }

    private func names(of panes: [Pane]) -> [String] {
        panes.map(\.pane).map(CloseWarning.paneName)
    }
}
