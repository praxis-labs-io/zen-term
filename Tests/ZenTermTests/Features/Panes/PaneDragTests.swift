import AppKit
import PaneKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .scopedMotion)
@MainActor
final class PaneDragTests {
    private let host = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    private var dropped: [PaneDrag.Target] = []
    private let landing = PaneDrag.Answer(
        target: .slot(.rootEdge(.left)), shows: .preview(CGRect(x: 0, y: 0, width: 200, height: 600), label: nil))
    private let refusal = PaneDrag.Answer(
        target: .slot(.rootEdge(.right)), shows: .refused(CGRect(x: 0, y: 0, width: 800, height: 600)))

    private func drag() -> PaneDrag {
        PaneDrag(
            over: host,
            answer: { [landing, refusal] point, _ in
                if point.x < 100 { return landing }
                return point.x > 700 ? refusal : nil
            },
            drop: { [weak self] in self?.dropped.append($0) })
    }

    @Test func thePreviewFollowsWhatLiesUnderThePointer() {
        let drag = drag()
        drag.move(to: NSPoint(x: 50, y: 300))
        #expect(drag.shown == landing.shows)
        drag.move(to: NSPoint(x: 400, y: 300))
        #expect(drag.shown == .nothing)
        drag.move(to: NSPoint(x: 750, y: 300))
        #expect(drag.shown == refusal.shows)
        drag.cancel()
    }

    @Test func aReleaseOverAPreviewedSlotDropsThere() {
        let drag = drag()
        drag.move(to: NSPoint(x: 400, y: 300))
        drag.end(at: NSPoint(x: 50, y: 300))
        #expect(dropped == [landing.target])
        #expect(drag.isOver)
    }

    @Test func aReleaseOverARefusedTargetOrOverNothingDropsNothing() {
        drag().end(at: NSPoint(x: 750, y: 300))
        drag().end(at: NSPoint(x: 400, y: 300))
        #expect(dropped.isEmpty)
    }

    @Test func escapeEndsTheDrag_andALaterReleaseDropsNothing() throws {
        let drag = drag()
        drag.move(to: NSPoint(x: 50, y: 300))
        let keys = KeyInterceptor()
        var modeKeys = 0
        keys.modeHandler = { _ in
            modeKeys += 1
            return true
        }
        keys.beginCapture { _ in modeKeys += 1 }

        #expect(keys.route(try TypedKey.escape.event()) == nil)

        #expect(drag.isOver)
        #expect(modeKeys == 0, "the drag takes Escape before a capture or a mode")
        #expect(keys.route(try TypedKey.escape.event()) == nil)
        #expect(modeKeys == 1, "with the drag over, Escape is the chrome's again")
        drag.end(at: NSPoint(x: 50, y: 300))
        #expect(dropped.isEmpty)
    }
}
