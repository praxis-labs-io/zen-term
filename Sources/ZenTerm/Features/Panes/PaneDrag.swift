import AppKit
import PaneKit

// One drag of a pane by its header: what lies under the pointer, the mark of it, and the drop.
final class PaneDrag {
    enum Target: Equatable {
        case slot(PaneSlot)
        case drawer(DrawerEdge)
    }

    struct Answer: Equatable {
        let target: Target
        let shows: PaneDropMark
    }

    private let overlay = PaneDropOverlay()
    private let answer: (CGPoint, NSView) -> Answer?
    private let dimming: (NSView) -> CGRect?
    private let drop: (Target) -> Void
    private var under: Answer?
    private(set) var isOver = false

    var mark: PaneDropMark? { overlay.mark }
    var dimmed: CGRect? { overlay.dimmed }

    // `answer` takes a point in the given view's coordinates, from its top left, and `dimming` gives the frame of
    // the pane in hand there, asked again at each move since the layout can reflow under a drag.
    init(
        over host: NSView, dimming: @escaping (NSView) -> CGRect? = { _ in nil },
        answer: @escaping (CGPoint, NSView) -> Answer?, drop: @escaping (Target) -> Void
    ) {
        self.answer = answer
        self.dimming = dimming
        self.drop = drop
        overlay.frame = host.bounds
        overlay.autoresizingMask = [.width, .height]
        host.addSubview(overlay)
        overlay.dimmed = dimming(overlay)
    }

    func move(to windowPoint: NSPoint) {
        guard !isOver else { return }
        NSCursor.closedHand.set()
        track(windowPoint)
    }

    private func track(_ windowPoint: NSPoint) {
        under = answer(overlay.convert(windowPoint, from: nil), overlay)
        overlay.dimmed = dimming(overlay)
        overlay.mark = under?.shows
    }

    // The pointer is over something that covers the panes.
    func leave() {
        under = nil
        overlay.mark = nil
    }

    func end(at windowPoint: NSPoint) {
        guard !isOver else { return }
        track(windowPoint)
        let landing = under
        finish()
        if let landing, landing.shows.tone == .takes { drop(landing.target) }
    }

    func cancel() {
        guard !isOver else { return }
        finish()
    }

    private func finish() {
        isOver = true
        overlay.removeFromSuperview()
    }

    isolated deinit { cancel() }
}
