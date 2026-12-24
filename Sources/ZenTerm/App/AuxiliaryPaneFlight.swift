import AppKit
import TabKit

struct AuxiliaryPaneFlight {
    private let flight: TabPaneFlight
    private weak var tab: TabController?
    private weak var floats: ToolFloatController?
    private let tabID: TabID
    private let touchesScratch: Bool
    private let occupants: Set<Int>

    init?(_ plan: PaneMovePlan, in window: WindowController, tab: TabController, leading token: Int) {
        guard plan.transfersAuxiliaryPane(in: window.activeWorkspace.activeID) else { return nil }
        let holder = plan.pane.tab
        var cards = tab.flightDrawers
        if plan.touchesScratch, let overlay = window.floats.scratchOverlay(in: holder),
            let scratch = window.floats.scratch(in: holder)
        {
            cards[scratch.token] = overlay.cardView
        }
        guard let flight = TabPaneFlight(in: window.window, tab: tab, moving: token, including: cards)
        else { return nil }
        self.flight = flight
        self.tab = tab
        floats = window.floats
        tabID = holder
        touchesScratch = plan.touchesScratch
        let displaced = plan.place.container.flatMap {
            PaneHandover.occupant(of: $0, tab: { _ in tab }, floats: window.floats)
        }
        occupants = Set([plan.pane.token, displaced?.token].compactMap(\.self))
    }

    func play() {
        guard let tab, let floats else { return }
        var cards = tab.flightDrawers.filter { !Motion.isSlidingDrawer($0.value) }
        let overlay = touchesScratch ? floats.scratchOverlay(in: tabID) : nil
        if let overlay, let scratch = floats.scratch(in: tabID) { cards[scratch.token] = overlay.cardView }
        flight.play(including: cards, pointerOverlay: overlay, isolating: overlay == nil ? [] : occupants)
    }
}
