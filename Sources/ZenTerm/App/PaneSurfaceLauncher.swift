import Foundation
import ServerKit
import TerminalKit

@MainActor
final class PaneSurfaceLauncher {
    private weak var terminalServer: TerminalServer?
    private weak var reattachments: PaneReattachments?
    private let appProfileSurfaces = NSHashTable<AnyObject>.weakObjects()
    private let onProfileReady: (SurfaceID) -> Void

    init(
        terminalServer: TerminalServer?, reattachments: PaneReattachments?,
        onProfileReady: @escaping (SurfaceID) -> Void = { _ in }
    ) {
        self.terminalServer = terminalServer
        self.reattachments = reattachments
        self.onProfileReady = onProfileReady
    }

    func agentSetupProfile(for surface: TerminalSurface?) -> AgentSetupOffer.Profile {
        guard let surface, surface.isStarted, appProfileSurfaces.contains(surface) else { return .external }
        if let terminalServer, terminalServer.serves(surface), terminalServer.address(of: surface) == nil {
            return .external
        }
        return .app
    }

    func startDirect(_ surface: TerminalSurface, _ launch: TerminalSurfaceConfig) {
        recordProfile(for: surface, launch: launch)
        surface.start(launch)
    }

    func start(
        labels: [String: String], reattaching kept: String? = nil, requiresServer: Bool = false,
        rerun: (@MainActor (Int) async -> TerminalSurfaceConfig?)? = nil
    ) -> SurfaceStart {
        { [weak self] surface, id, launch, own in
            guard let self else {
                if requiresServer { surface.delegate?.surfaceDidFailToStart(surface) } else { surface.start(launch) }
                return
            }
            guard let terminalServer else {
                if requiresServer {
                    surface.delegate?.surfaceDidFailToStart(surface)
                } else {
                    startDirect(surface, launch)
                }
                return
            }
            let config = PaneEnvironment.leavingThisMac(ShellLaunch.resolvingShell(launch))
            let token = launch.environment[NavSocketServer.paneTokenKey]
            var labels = labels.merging(own) { $1 }
            labels[ServerLabel.pane] = token
            let pane = token.flatMap(Int.init)
            let started: (TerminalSurfaceConfig) -> Void = { [weak self, weak surface] config in
                guard let self, let surface else { return }
                recordProfile(for: surface, launch: config)
                if agentSetupProfile(for: surface) != .external { onProfileReady(id) }
            }
            if let address = kept ?? pane.flatMap({ self.reattachments?.take(token: $0) }) {
                appProfileSurfaces.remove(surface)
                let isAdoption = reattachments?.takeAdoption(of: address) == true
                terminalServer.reattach(
                    surface, to: address, config, labels: labels, startingFreshWhenGone: !isAdoption,
                    onFreshLaunch: started,
                    rerun: pane.flatMap { pane in rerun.map { rerun in { await rerun(pane) } } })
            } else {
                terminalServer.start(
                    surface, config, labels: labels, requiresServer: requiresServer, onStart: { started(launch) })
            }
        }
    }

    private func recordProfile(for surface: TerminalSurface, launch: TerminalSurfaceConfig) {
        if launch.machine == nil, launch.environment["HOME"] == nil {
            appProfileSurfaces.add(surface)
        } else {
            appProfileSurfaces.remove(surface)
        }
    }
}
