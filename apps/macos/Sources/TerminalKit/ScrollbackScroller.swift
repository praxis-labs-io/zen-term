import AppKit
internal import GhosttyKit

// Scrolls a pane by the pixel, or hands the wheel to the program that takes it. libghostty holds the position, so
// output, jumps and trims need no syncing.
final class ScrollbackScroller: NSObject {
    // The setting's default, at which the text moves as far as the fingers do.
    private static let trackingMultiplier = 1.5

    var multiplier = trackingMultiplier

    private unowned let view: GhosttyHostView
    private let onMove: (TerminalScrollPosition) -> Void
    private var lastMove: TimeInterval = 0
    private var physics = ScrollPhysics()
    private var link: CADisplayLink?

    init(view: GhosttyHostView, onMove: @escaping (TerminalScrollPosition) -> Void) {
        self.view = view
        self.onMove = onMove
    }

    // The renderer reports a move a frame or two after it.
    var hasJustMoved: Bool { CACurrentMediaTime() - lastMove < 0.1 }

    // How far the grid sits above the view's top, with the part of a row it is scrolled by.
    var hiddenTop: CGFloat {
        let shift = view.surfacePtr.flatMap(place).map { $0.shift * $0.rowHeight } ?? 0
        return view.canvas.frame.maxY - view.bounds.height + shift
    }

    private struct Place {
        var position: ghostty_surface_scroll_s
        var rowHeight: CGFloat

        var shift: CGFloat { CGFloat(position.shift) }
        var lowestRow: Double { Double(position.total) - Double(position.len) }
        var offset: CGFloat { CGFloat(Double(position.top) + position.shift) * rowHeight }
        var extent: ScrollPhysics.Extent {
            ScrollPhysics.Extent(
                limit: CGFloat(lowestRow) * rowHeight, viewport: CGFloat(position.len) * rowHeight)
        }
    }

    // Nil while the program on screen takes the wheel.
    private func place(on surfacePtr: ghostty_surface_t) -> Place? {
        var position = ghostty_surface_scroll_s()
        guard ghostty_surface_scroll_position(surfacePtr, &position) else { return nil }
        let rowHeight = CGFloat(ghostty_surface_size(surfacePtr).cell_height_px) / view.backingScale
        return rowHeight > 0 ? Place(position: position, rowHeight: rowHeight) : nil
    }

    // Reports every pixel, as libghostty reports a change of row only and the chrome draws over the text.
    private func move(_ surfacePtr: ghostty_surface_t, to offset: CGFloat, from place: Place) {
        guard offset != place.offset else { return }
        let row = Double(offset / place.rowHeight)
        let isAtBottom = offset >= place.extent.limit
        ghostty_surface_scroll_to(surfacePtr, isAtBottom ? row - place.lowestRow : row, isAtBottom)
        lastMove = CACurrentMediaTime()
        guard let moved = self.place(on: surfacePtr)?.position else { return }
        onMove(TerminalScrollPosition(total: Int(moved.total), offset: Int(moved.top), viewport: Int(moved.len)))
    }

    func scroll(_ event: NSEvent) {
        guard let surfacePtr = view.surfacePtr else { return }
        let speed = multiplier / Self.trackingMultiplier
        guard let place = place(on: surfacePtr) else {
            stop()
            return sendToProgram(event, speed: speed, on: surfacePtr)
        }
        guard event.hasPreciseScrollingDeltas else { return turnWheel(event, on: surfacePtr, from: place) }
        let delta = -event.scrollingDeltaY * speed
        let time = event.timestamp
        if !event.momentumPhase.isEmpty {
            move(surfacePtr, to: physics.coast(by: delta, from: place.offset, in: place.extent, at: time), from: place)
        } else {
            if !event.phase.isDisjoint(with: [.mayBegin, .began]) { physics.touch() }
            let dragged = physics.drag(by: delta, from: place.offset, in: place.extent, at: time)
            move(surfacePtr, to: dragged, from: place)
            if event.phase.isEmpty || !event.phase.isDisjoint(with: [.ended, .cancelled]) {
                physics.release(at: dragged, in: place.extent, at: time)
            }
        }
        run()
    }

    // Sets only the precision bit: ghostty ignores momentum phase, and macOS's decaying deltas give the coast.
    private func sendToProgram(_ event: NSEvent, speed: CGFloat, on surfacePtr: ghostty_surface_t) {
        let isPrecise = event.hasPreciseScrollingDeltas
        let scale = isPrecise ? speed * view.backingScale : 1
        ghostty_surface_mouse_scroll(
            surfacePtr, event.scrollingDeltaX * scale, event.scrollingDeltaY * scale, isPrecise ? 1 : 0)
    }

    // macOS reports a slow notch as a tenth of a line, so the least a notch moves is one.
    private func turnWheel(_ event: NSEvent, on surfacePtr: ghostty_surface_t, from place: Place) {
        let lines = -event.scrollingDeltaY
        guard lines != 0 else { return }
        let notch = lines < 0 ? min(lines, -1) : max(lines, 1)
        let distance = notch * 3 * place.rowHeight
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            return move(surfacePtr, to: place.extent.clamped(place.offset + distance), from: place)
        }
        physics.wheel(by: distance, at: CACurrentMediaTime())
        run()
    }

    private func run() {
        guard physics.isMoving else { return stop() }
        guard link == nil else { return }
        let display = view.displayLink(target: self, selector: #selector(tick))
        display.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        display.add(to: .main, forMode: .common)
        link = display
    }

    @objc private func tick() {
        guard let surfacePtr = view.surfacePtr, let place = place(on: surfacePtr) else { return stop() }
        move(
            surfacePtr, to: physics.step(from: place.offset, in: place.extent, at: CACurrentMediaTime()), from: place)
        if !physics.isMoving { stop() }
    }

    func stop() {
        physics.stop()
        link?.invalidate()
        link = nil
    }
}
