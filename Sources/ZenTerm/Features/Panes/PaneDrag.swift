import AppKit
import PaneKit

// One drag of a pane by its header: what lies under the pointer, the preview of it, the drop, and Escape.
final class PaneDrag {
    enum Target: Equatable {
        case slot(PaneSlot)
        case drawer(DrawerEdge)
    }

    struct Answer: Equatable {
        let target: Target
        let shows: PaneDropOverlay.Shown
    }

    private let overlay = PaneDropOverlay()
    private let answer: (CGPoint, NSView) -> Answer?
    private let drop: (Target) -> Void
    private var keyMonitor: Any?
    private var under: Answer?
    private(set) var isOver = false

    var shown: PaneDropOverlay.Shown { overlay.shown }

    // `answer` takes a point in the given view's coordinates, from its top left.
    init(over host: NSView, answer: @escaping (CGPoint, NSView) -> Answer?, drop: @escaping (Target) -> Void) {
        self.answer = answer
        self.drop = drop
        overlay.frame = host.bounds
        overlay.autoresizingMask = [.width, .height]
        host.addSubview(overlay)
        NSCursor.closedHand.push()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == Self.escape else { return event }
            self.cancel()
            return nil
        }
    }

    private static let escape: UInt16 = 53

    func move(to windowPoint: NSPoint) {
        guard !isOver else { return }
        under = answer(overlay.convert(windowPoint, from: nil), overlay)
        overlay.shown = under?.shows ?? .nothing
    }

    func end(at windowPoint: NSPoint) {
        guard !isOver else { return }
        move(to: windowPoint)
        let landing = under
        finish()
        if let landing, case .preview = landing.shows { drop(landing.target) }
    }

    func cancel() {
        guard !isOver else { return }
        finish()
    }

    private func finish() {
        isOver = true
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        NSCursor.pop()
        overlay.removeFromSuperview()
    }

    isolated deinit { cancel() }
}
