import AppKit

// Turns a press on a view into a drag once it travels. It follows the pointer until the release, wherever the pressed
// view goes meanwhile, and holds Escape and the cursor rects with it.
final class DragHandle {
    enum Phase { case began, moved, ended, cancelled }

    // Points are in the window's coordinates.
    var onDrag: ((Phase, NSPoint) -> Void)?
    private var pressPoint: NSPoint?
    private var travelled = false
    private weak var window: NSWindow?
    private var monitor: Any?

    func press(_ event: NSEvent, in window: NSWindow?) {
        guard onDrag != nil else { return }
        self.window = window
        pressPoint = event.locationInWindow
        travelled = false
        KeyInterceptor.endDragOnEscape = { [weak self] in self?.cancel() }
        // Held by the monitor, since the view that owns this can leave its window before the release.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) {
            [self] in
            follow($0)
        }
    }

    // Nil once the press has become a drag, so the pressed view never takes the release as a click.
    func follow(_ event: NSEvent) -> NSEvent? {
        if event.type == .leftMouseDown {
            abandon()
            return event
        }
        let point = event.locationInWindow
        guard event.type != .leftMouseUp else {
            let wasDragging = travelled && pressPoint != nil
            finish()
            if wasDragging { onDrag?(.ended, point) }
            return travelled ? nil : event
        }
        guard let pressPoint else { return travelled ? nil : event }
        if !travelled {
            guard hypot(point.x - pressPoint.x, point.y - pressPoint.y) > ChromeMetrics.Spacing.s4 else { return event }
            travelled = true
            window?.disableCursorRects()
            onDrag?(.began, pressPoint)
        }
        onDrag?(.moved, point)
        return nil
    }

    private func cancel() {
        let wasDragging = travelled && pressPoint != nil
        letGo()
        if wasDragging { onDrag?(.cancelled, .zero) }
    }

    // A menu that opens during a press takes its release, so the next press anywhere ends what that one left.
    private func abandon() {
        cancel()
        finish()
    }

    private func letGo() {
        guard pressPoint != nil else { return }
        pressPoint = nil
        KeyInterceptor.endDragOnEscape = nil
        guard travelled else { return }
        window?.enableCursorRects()
        NSCursor.arrow.set()
    }

    private func finish() {
        letGo()
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
    }
}
