import TabKit
import ZenTermCore

struct ToolbarButtonVisibility {
    var hidden: Set<ToolbarButton>
    /// Held across updates, since `update` only re-decides an off-screen button.
    private var surfaced: Set<ToolbarButton> = []
    private var tab: TabID?

    init(hidden: Set<ToolbarButton>) {
        self.hidden = hidden
    }

    func isVisible(_ button: ToolbarButton) -> Bool {
        !hidden.contains(button) || surfaced.contains(button)
    }

    /// An on-screen button holds, so it doesn't vanish under the pointer or flash on open.
    mutating func update(
        tab: TabID?, overlay: OverlayState, scratchIsBusy: Bool, scratchHoldsPage: Bool,
        wantingAttention: Set<ToolbarButton>, onScreen: Set<ToolbarButton>
    ) {
        if tab != self.tab {
            self.tab = tab
            surfaced = []
        }
        var needingHandle = wantingAttention
        if overlay.bottomBusy || overlay.bottomHoldsPage { needingHandle.insert(.bottomDrawer) }
        if overlay.rightBusy || overlay.rightHoldsPage { needingHandle.insert(.rightDrawer) }
        if scratchIsBusy || scratchHoldsPage { needingHandle.insert(.scratch) }
        surfaced = surfaced.intersection(onScreen).union(needingHandle.subtracting(onScreen)).intersection(hidden)
    }
}
