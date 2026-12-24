import AppKit

struct TabPaneFlight {
    private let capture: PaneFlightCapture
    private weak var scope: NSView?
    private weak var tab: TabController?

    init?(
        in window: HostWindow, tab: TabController, moving token: Int, fallback: Int? = nil,
        including extra: [Int: NSView] = [:]
    ) {
        guard let scope = window.contentView else { return nil }
        let tiles = tab.flightTiles.merging(extra) { _, auxiliary in auxiliary }
        guard let capture = PaneFlightCapture(in: scope, tab: tab.view, from: tiles, moving: token, fallback: fallback)
        else { return nil }
        self.capture = capture
        self.scope = scope
        self.tab = tab
    }

    func play(
        including extra: [Int: NSView] = [:], pointerOverlay: NSView? = nil, isolating: Set<Int> = []
    ) {
        guard let scope, let tab else { return }
        scope.layoutSubtreeIfNeeded()
        let tiles = tab.flightTiles.merging(extra) { _, auxiliary in auxiliary }
        let destinationScope = pointerOverlay == nil ? tab.view : scope
        capture.play(in: destinationScope, to: tiles, pointerOverlay: pointerOverlay, isolating: isolating)
    }
}
