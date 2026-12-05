import TerminalKit

final class LinkStateRecorder: TerminalSurfaceDelegate {
    var states: [TerminalLinkState] = []
    var exited = false

    func surface(_ s: TerminalSurface, linkStateDidChange state: TerminalLinkState) {
        if states.last != state { states.append(state) }
    }

    func surfaceDidExit(_ s: TerminalSurface, code: Int32?) { exited = true }
}
