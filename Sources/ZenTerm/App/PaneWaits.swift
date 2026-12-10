import ControlProtocol
import Foundation

// App-wide, since a wait's caller and the pane it waits on can sit in different windows. Main-thread only.
final class PaneWaits {
    private(set) var pending: [PaneWait] = []
    var onPendingChanged: (() -> Void)?
    var clock: MainClock = TimerClock()

    var waitedSurfaces: Set<SurfaceID> { Set(pending.map(\.watched.surfaceID)) }

    func hold(_ wait: PaneWait, timeout: TimeInterval, hangup: ControlHangup) {
        track(wait)
        wait.start(timeout: timeout, clock: clock)
        hangup.onHangup { [weak wait] in wait?.cancel() }
    }

    func agentStopped(_ surface: SurfaceID) {
        for wait in waits(on: surface) { wait.agentStopped() }
    }

    func commandFinished(_ surface: SurfaceID, exitCode: Int?) {
        for wait in waits(on: surface) { wait.commandFinished(exitCode: exitCode) }
    }

    func panesClosed(_ surfaces: [SurfaceID]) {
        let closed = Set(surfaces)
        for wait in pending.filter({ closed.contains($0.watched.surfaceID) }) { wait.closed() }
    }

    private func track(_ wait: PaneWait) {
        pending.append(wait)
        wait.onAnswered = { [weak self, weak wait] in
            self?.pending.removeAll { $0 === wait }
            self?.onPendingChanged?()
        }
        onPendingChanged?()
    }

    private func waits(on surface: SurfaceID) -> [PaneWait] { pending.filter { $0.watched.surfaceID == surface } }
}
