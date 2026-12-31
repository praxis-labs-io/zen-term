import AppKit

// Draws the trail over the whole window. Core Animation runs each flight, so a busy main thread drops none of its frames.
final class CursorTrailView: NSView {
    // The fade from the cursor back along its path, close to the fifth power the bundled shader fades by.
    private static let fade: [(location: Double, alpha: CGFloat)] = [
        (0, 1), (0.15, 0.44), (0.3, 0.17), (0.5, 0.03), (1, 0),
    ]

    private static let framesPerSecond = 120.0
    private static let flightKey = "cursorTrail.flight"

    private let fill = CAGradientLayer()
    private let shape = CAShapeLayer()
    private var flight: CursorTrailFlight?
    private var resting: CGRect?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        fill.mask = shape
        fill.isHidden = true
        fill.locations = Self.fade.map { NSNumber(value: $0.location) }
        layer?.addSublayer(fill)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { forget() }
    }

    func forget() {
        resting = nil
        land()
    }

    func settle(at rect: CGRect) {
        resting = rect
        land()
    }

    // A move that interrupts another starts from where the trail is drawn.
    func move(to rect: CGRect, color: NSColor) {
        guard rect != resting else { return }
        let now = CACurrentMediaTime()
        let from = shownQuad(at: now) ?? resting.map(CursorTrailFlight.Quad.init)
        resting = rect
        guard let from, !Motion.isReduceMotionEnabled(), window?.occlusionState.contains(.visible) == true,
            let next = CursorTrailFlight(from: from, to: rect, at: now, duration: Motion.cursorTrailDuration)
        else { return land() }
        fly(next, color: color.cgColor)
    }

    // Core Animation starts a flight at the next commit, which a busy main thread can hold back past `began`.
    private func shownQuad(at now: TimeInterval) -> CursorTrailFlight.Quad? {
        guard let flight else { return nil }
        guard let started = shape.animation(forKey: Self.flightKey)?.beginTime, started > 0 else { return flight.start }
        return flight.quad(at: flight.began + shape.convertTime(now, from: nil) - started)
    }

    private func land() {
        flight = nil
        shape.removeAnimation(forKey: Self.flightKey)
        withoutActions { fill.isHidden = true }
    }

    private func fly(_ next: CursorTrailFlight, color: CGColor) {
        flight = next
        let outlines = outlines(of: next)
        let box = outlines.reduce(CGRect.null) { $0.union($1.boundingBoxOfPath) }
        guard !box.isEmpty else { return land() }
        func unit(_ point: CGPoint) -> CGPoint {
            CGPoint(x: (point.x - box.minX) / box.width, y: (point.y - box.minY) / box.height)
        }
        var toBox = CGAffineTransform(translationX: -box.minX, y: -box.minY)
        withoutActions {
            fill.frame = box
            fill.colors = Self.fade.compactMap { color.copy(alpha: $0.alpha) }
            fill.startPoint = unit(CGPoint(x: next.target.midX, y: next.target.midY))
            fill.endPoint = unit(next.start.center)
            fill.isHidden = false
            shape.frame = fill.bounds
            shape.contentsScale = window?.backingScaleFactor ?? shape.contentsScale
        }
        let flying = CAKeyframeAnimation(keyPath: "path")
        flying.calculationMode = .discrete
        flying.values = outlines.compactMap { $0.copy(using: &toBox) }
        flying.duration = next.duration
        let landed: () -> Void = { [weak self] in
            guard let self, self.flight?.began == next.began else { return }
            self.land()
        }
        Motion.run(completion: landed) { shape.add(flying, forKey: Self.flightKey) }
    }

    // The cursor's own cell is cut out, so the trail never covers the character under it.
    private func outlines(of flight: CursorTrailFlight) -> [CGPath] {
        let cell = CGPath(rect: flight.target, transform: nil)
        let count = max(1, Int((flight.duration * Self.framesPerSecond).rounded()))
        return (0..<count).map { frame in
            let quad = CGMutablePath()
            quad.addLines(
                between: flight.quad(at: flight.began + flight.duration * Double(frame) / Double(count)).corners)
            quad.closeSubpath()
            return quad.subtracting(cell)
        }
    }

    private func withoutActions(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
