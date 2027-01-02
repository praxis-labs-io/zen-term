import ControlProtocol
import ZenTermCore

// What a close ends, with the running panes and tool floats its refusal lists.
struct ListedCloseStakes: Equatable {
    let stakes: CloseStakes
    let panes: [ListResult.Pane]
    let floats: [String]

    // Nil when the close needs no `force`.
    func refusal(closing name: String) -> ControlError? {
        CloseRefusal.error(
            closing: name, closesWindow: stakes.closesWindow, closesOtherWindows: Int(stakes.closesOtherWindows),
            isRunning: stakes.isRunning, panes: panes, floats: floats)
    }
}
