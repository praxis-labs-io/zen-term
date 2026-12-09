import ControlProtocol

struct CloseStakes: Equatable {
    let closesWindow: Bool
    var closesOtherWindows = 0
    let isRunning: Bool
    let panes: [ListResult.Pane]
    let floats: [String]

    var needsForce: Bool { closesWindow || closesOtherWindows > 0 || isRunning }
}
