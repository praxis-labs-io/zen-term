import AgentSetup
import Foundation
import ServerKit
import TerminalKit

@MainActor
final class PaneSurfaceLauncher {
    private weak var terminalServer: TerminalServer?
    private weak var reattachments: PaneReattachments?
    private let appProfileSurfaces = NSHashTable<AnyObject>.weakObjects()

    init(terminalServer: TerminalServer?, reattachments: PaneReattachments?) {
        self.terminalServer = terminalServer
        self.reattachments = reattachments
    }

    func usesAppProfile(_ surface: TerminalSurface) -> Bool { appProfileSurfaces.contains(surface) }

    func startDirect(_ surface: TerminalSurface, _ launch: TerminalSurfaceConfig) {
        recordProfile(for: surface, launch: launch)
        surface.start(launch)
    }

    func start(
        labels: [String: String], reattaching kept: String? = nil,
        rerun: (@MainActor (Int) async -> TerminalSurfaceConfig?)? = nil
    ) -> SurfaceStart {
        { [weak self] surface, _, launch, own in
            guard let self else { return surface.start(launch) }
            guard let terminalServer else { return startDirect(surface, launch) }
            let config = PaneEnvironment.leavingThisMac(ShellLaunch.resolvingShell(launch))
            let token = launch.environment[NavSocketServer.paneTokenKey]
            var labels = labels.merging(own) { $1 }
            labels[ServerLabel.pane] = token
            let pane = token.flatMap(Int.init)
            if let address = kept ?? pane.flatMap({ self.reattachments?.take(token: $0) }) {
                appProfileSurfaces.remove(surface)
                let isAdoption = reattachments?.takeAdoption(of: address) == true
                terminalServer.reattach(
                    surface, to: address, config, labels: labels, startingFreshWhenGone: !isAdoption,
                    rerun: rerunForSurface(surface, pane: pane, rerun: rerun))
            } else {
                recordProfile(for: surface, launch: launch)
                terminalServer.start(surface, config, labels: labels)
            }
        }
    }

    private func rerunForSurface(
        _ surface: TerminalSurface, pane: Int?, rerun: (@MainActor (Int) async -> TerminalSurfaceConfig?)?
    ) -> (@MainActor () async -> TerminalSurfaceConfig?)? {
        guard let pane, let rerun else { return nil }
        return { [weak self, weak surface] in
            guard let launch = await rerun(pane) else { return nil }
            if let surface { self?.recordProfile(for: surface, launch: launch) }
            return launch
        }
    }

    private func recordProfile(for surface: TerminalSurface, launch: TerminalSurfaceConfig) {
        if launch.machine == nil, launch.environment[ManagedAgent.codex.configEnvironmentKey] == nil,
            launch.environment["HOME"] == nil
        {
            appProfileSurfaces.add(surface)
        } else {
            appProfileSurfaces.remove(surface)
        }
    }
}
