import ServerKit
import TerminalKit

@MainActor
struct PaneSurfaceLauncher {
    weak var terminalServer: TerminalServer?
    weak var reattachments: PaneReattachments?

    func start(
        labels: [String: String], reattaching kept: String? = nil,
        rerun: (@MainActor (Int) async -> TerminalSurfaceConfig?)? = nil
    ) -> SurfaceStart {
        guard let terminalServer else { return startSurfaceNow }
        return { [weak reattachments, weak terminalServer] surface, _, launch, own in
            guard let terminalServer else { return surface.start(launch) }
            let config = PaneEnvironment.leavingThisMac(ShellLaunch.resolvingShell(launch))
            let token = launch.environment[NavSocketServer.paneTokenKey]
            var labels = labels.merging(own) { $1 }
            labels[ServerLabel.pane] = token
            let pane = token.flatMap(Int.init)
            if let address = kept ?? pane.flatMap({ reattachments?.take(token: $0) }) {
                let isAdoption = reattachments?.takeAdoption(of: address) == true
                terminalServer.reattach(
                    surface, to: address, config, labels: labels, startingFreshWhenGone: !isAdoption,
                    rerun: pane.flatMap { pane in rerun.map { rerun in { await rerun(pane) } } })
            } else {
                terminalServer.start(surface, config, labels: labels)
            }
        }
    }
}
