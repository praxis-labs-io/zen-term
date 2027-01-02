import TabKit

// What moving a tab's only tiled pane, with nothing swapped back, does to the tab it leaves.
enum LastPaneMove: Equatable {
    case keepsTab
    case closesTab
    case refused

    // Nil unless the pane is its tab's only tiled one. A move, the picker's New Tab row and a drag all ask here.
    static func of(
        _ pane: PaneMovePlan.Pane, toNewTabBeside: Bool, staysInTab: Bool = false,
        closeStakes: (TabID, Set<Int>) -> CloseStakes?
    ) -> LastPaneMove? {
        guard pane.isOnlyTiled else { return nil }
        return .outcome(
            toNewTabBeside: toNewTabBeside, staysInTab: staysInTab,
            stakes: closeStakes(pane.tab, Set([pane.token] + pane.floats)))
    }

    // The pane lands before its tab would close, so a window that close would take stops nothing.
    static func outcome(toNewTabBeside: Bool, staysInTab: Bool = false, stakes: CloseStakes?) -> LastPaneMove {
        if staysInTab { return .keepsTab }
        if let stakes, stakes.isRunning || stakes.closesOtherWindows > 0 { return .keepsTab }
        return toNewTabBeside ? .refused : .closesTab
    }
}
