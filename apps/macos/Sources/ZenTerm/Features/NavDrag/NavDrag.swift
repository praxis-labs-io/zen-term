import AppKit

// One drag over the window: the tooltip naming what is in hand, and in the tab bar and the nav what lies under the pointer,
// its mark, and what shows once the pointer rests.
final class NavDrag {
    private let overlay: NavDropOverlay
    private let clock: MainClock
    private let answer: (CGPoint) -> NavDropPlan.Answer
    private let show: (NavDropPlan.Place) -> Void
    private var under = NavDropPlan.Answer()
    private var rest: MainClock.Cancel?

    var shown: NavDropPlan.Shown { overlay.shown }

    // `answer` takes a point in `host`'s coordinates, from its top left.
    init(
        over host: NSView, carrying content: DragTooltip? = nil, clock: MainClock,
        answer: @escaping (CGPoint) -> NavDropPlan.Answer, show: @escaping (NavDropPlan.Place) -> Void
    ) {
        overlay = NavDropOverlay(carrying: content)
        self.clock = clock
        self.answer = answer
        self.show = show
        overlay.frame = host.bounds
        overlay.autoresizingMask = [.width, .height]
        host.addSubview(overlay)
    }

    func move(to windowPoint: NSPoint) {
        NSCursor.closedHand.set()
        track(windowPoint)
    }

    private func track(_ windowPoint: NSPoint) {
        let point = overlay.convert(windowPoint, from: nil)
        overlay.moveTooltip(to: point)
        let next = answer(point)
        overlay.shown = next.shows
        let held = under.holds
        under = next
        guard next.holds != held else { return }
        rest?()
        rest = next.holds.map { place in
            clock.schedule(after: Motion.dragHold) { [weak self] in
                self?.rest = nil
                self?.show(place)
            }
        }
    }

    // What the release lands on, if anything here takes it.
    func end(at windowPoint: NSPoint) -> NavDropPlan.Drop? {
        track(windowPoint)
        return under.drop
    }

    isolated deinit {
        rest?()
        overlay.removeFromSuperview()
    }
}
