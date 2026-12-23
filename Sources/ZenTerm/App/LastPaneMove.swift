// What moving a tab's only tiled pane, with nothing swapped back, does to the tab it leaves.
enum LastPaneMove: Equatable {
    case keepsTab
    case closesTab
    case refused

    // The pane lands before its tab would close, so a window that close would take stops nothing.
    static func outcome(toNewTabBeside: Bool, staysInTab: Bool = false, stakes: CloseStakes?) -> LastPaneMove {
        if staysInTab { return .keepsTab }
        if let stakes, stakes.isRunning || stakes.closesOtherWindows > 0 { return .keepsTab }
        return toNewTabBeside ? .refused : .closesTab
    }
}
