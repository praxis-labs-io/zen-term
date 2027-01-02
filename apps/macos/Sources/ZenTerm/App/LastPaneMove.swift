import TabKit
import ZenTermCore

extension LastPaneMove {
    // Nil unless the pane is its tab's only tiled one. A move, the picker's New Tab row and a drag all ask here.
    static func of(
        _ pane: PaneMovePlan.Pane, toNewTabBeside: Bool, staysInTab: Bool = false,
        closeStakes: (TabID, Set<Int>) -> CloseStakes?
    ) -> LastPaneMove? {
        guard pane.isOnlyTiled else { return nil }
        return lastPaneMove(
            toNewTabBeside: toNewTabBeside, staysInTab: staysInTab,
            stakes: closeStakes(pane.tab, Set([pane.token] + pane.floats)))
    }
}
