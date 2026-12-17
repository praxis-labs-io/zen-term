/// The errors a close answers when it would close a window or stop work without `force`, or names no target.
public enum CloseRefusal {
    /// `Closing <name> would ...`, naming the windows it closes and the running `panes` and `floats` it stops.
    public static func error(
        closing name: String, closesWindow: Bool = false, closesOtherWindows: Int = 0, isRunning: Bool,
        panes: [ListResult.Pane], floats: [String]
    ) -> ControlError {
        var consequences: [String] = []
        if closesWindow { consequences.append("close the window") }
        switch closesOtherWindows {
        case 0: break
        case 1: consequences.append("close another window")
        default: consequences.append("close \(closesOtherWindows) other windows")
        }
        if isRunning { consequences.append(stopping(panes, floats)) }
        return ControlError(
            .refused, "Closing \(name) would \(SpokenList.joined(consequences)).",
            details: ControlError.Details(
                panes: panes, floats: floats, closesWindow: closesWindow || closesOtherWindows > 0))
    }

    /// The `bad_request` a close with no target answers outside a pane, where `kind` is `tab`, `workspace` or `pane`.
    public static func unnamed(_ kind: String) -> ControlError {
        ControlError(.badRequest, "Name the \(kind) to close: outside a pane, zen has no \(kind) of its own.")
    }

    /// `stop <names>` for the running `panes` and `floats`, or `stop what it is running` when none is named.
    public static func stopping(_ panes: [ListResult.Pane], _ floats: [String]) -> String {
        let running = panes.map { $0.name ?? ($0.title.isEmpty ? "pane \($0.argument)" : $0.title) } + floats
        return running.isEmpty ? "stop what it is running" : "stop \(SpokenList.joined(running))"
    }
}
