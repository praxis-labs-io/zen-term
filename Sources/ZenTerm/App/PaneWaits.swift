import ControlProtocol
import Foundation

// App-wide, since a wait's caller and the pane it waits on can sit in different windows. Main-thread only.
final class PaneWaits {
    private(set) var pending: [PaneWait] = []
    private(set) var childrenWaits: [ChildrenWait] = []
    var onPendingChanged: (() -> Void)?
    var clock: MainClock = TimerClock()

    var waitedSurfaces: Set<SurfaceID> { Set(pending.map(\.watched.surfaceID)) }

    func hold(_ wait: PaneWait, timeout: TimeInterval, hangup: ControlHangup) {
        track(wait)
        hangup.onHangup { [weak wait] in wait?.cancel() }
        wait.start(timeout: timeout, clock: clock)
    }

    func hold(_ wait: ChildrenWait, timeout: TimeInterval, hangup: ControlHangup) {
        childrenWaits.append(wait)
        wait.onAnswered = { [weak self, weak wait] in self?.childrenWaits.removeAll { $0 === wait } }
        hangup.onHangup { [weak wait] in wait?.cancel() }
        wait.probes.forEach(track)
        wait.start(timeout: timeout, clock: clock)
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

    func sent(to surface: SurfaceID, from sender: Int?) {
        for wait in pending.filter({ $0.caller == surface }) { wait.messageArrived(from: sender) }
        for childrenWait in childrenWaits.filter({ $0.caller == surface }) { childrenWait.messageArrived(from: sender) }
    }

    private func track(_ wait: PaneWait) {
        pending.append(wait)
        wait.onAnswered = { [weak self, weak wait] in
            self?.pending.removeAll { $0 === wait }
            self?.onPendingChanged?()
        }
        onPendingChanged?()
    }

    func callers(answeredBy reason: WaitReason, on surface: SurfaceID) -> Set<SurfaceID> {
        let children = childrenWaits.filter { $0.answers(reason, from: surface) }.map(\.caller)
        return Set(waits(on: surface).filter { $0.answers(reason) }.compactMap(\.caller) + children)
    }

    func callers(watching surface: SurfaceID) -> Set<SurfaceID> {
        let children = childrenWaits.filter { $0.watches(surface) }.map(\.caller)
        return Set(waits(on: surface).compactMap(\.caller) + children)
    }

    private func waits(on surface: SurfaceID) -> [PaneWait] { pending.filter { $0.watched.surfaceID == surface } }
}
