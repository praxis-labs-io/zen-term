internal import ZenTermCore

/// The errors a close answers when it would close a window or stop work without `force`.
public enum CloseRefusal {
    /// `Closing <name> would ...`, naming the windows it closes and the running `panes` and `floats` it stops. Nil when
    /// it does neither.
    public static func error(
        closing name: String, closesWindow: Bool = false, closesOtherWindows: Int = 0, isRunning: Bool,
        panes: [ListResult.Pane], floats: [String]
    ) -> ControlError? {
        let stakes = CloseStakes(
            closesWindow: closesWindow, closesOtherWindows: UInt32(closesOtherWindows), isRunning: isRunning)
        return closeRefusal(name: name, stakes: stakes, stopping: names(panes, floats)).map { message in
            ControlError(
                .refused, message,
                details: ControlError.Details(
                    panes: panes, floats: floats, closesWindow: closesWindow || closesOtherWindows > 0))
        }
    }

    /// `stop <names>` for the running `panes` and `floats`, or `stop what it is running` when none is named.
    public static func stopping(_ panes: [ListResult.Pane], _ floats: [String]) -> String {
        stoppedWork(names: names(panes, floats))
    }

    private static func names(_ panes: [ListResult.Pane], _ floats: [String]) -> [String] {
        panes.map { $0.name ?? ($0.title.isEmpty ? "pane \($0.argument)" : $0.title) } + floats
    }
}
