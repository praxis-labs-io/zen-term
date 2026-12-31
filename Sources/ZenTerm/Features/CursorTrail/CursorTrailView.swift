import AppKit

// Draws the trail over the whole window. It holds no layer content and runs nothing while the cursor is still.
final class CursorTrailView: NSView {
    // Core Animation keeps its frames while the main thread is busy, but costs the window server more for each one.
    enum Runner { case displayLink, coreAnimation }
    enum Destination { case cursor, row }

    // The fade from the cursor back along its path, close to the fifth power the bundled shader fades by.
    private static let fade: [(location: Double, alpha: CGFloat)] = [
        (0, 1), (0.15, 0.44), (0.3, 0.17), (0.5, 0.03), (1, 0),
    ]
    // Clear where it meets a row, whose rounded highlight a hard edge would not fit.
    private static let rowFade: [(location: Double, alpha: CGFloat)] = [
        (0, 0), (0.15, 0.35), (0.3, 0.17), (0.5, 0.03), (1, 0),
    ]

    private static let framesPerSecond = 120.0
    private static let flightKey = "cursorTrail.flight"

    private let fill = CAGradientLayer()
    private let shape = CAShapeLayer()
    private var flight: CursorTrailFlight?
    private var link: CADisplayLink?
    private(set) var resting: CGRect?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        fill.mask = shape
        fill.isHidden = true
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
    func move(to rect: CGRect, color: NSColor, runner: Runner, destination: Destination = .cursor) {
        guard rect != resting else { return }
        let now = CACurrentMediaTime()
        let from = shownQuad(at: now) ?? resting.map(CursorTrailFlight.Quad.init)
        land()
        resting = rect
        guard let from, !Motion.isReduceMotionEnabled(), window?.occlusionState.contains(.visible) == true,
            let next = CursorTrailFlight(from: from, to: rect, at: now, duration: Motion.cursorTrailDuration)
        else { return }
        flight = next
        let ink = color.cgColor
        let fade = destination == .row ? Self.rowFade : Self.fade
        withoutActions {
            fill.locations = fade.map { NSNumber(value: $0.location) }
            fill.colors = fade.compactMap { ink.copy(alpha: $0.alpha) }
        }
        switch runner {
        case .displayLink: runOnDisplayLink(next, from: now)
        case .coreAnimation: runInCoreAnimation(next)
        }
    }

    // Core Animation starts a flight at the next commit, which a busy main thread can hold back past `began`.
    private func shownQuad(at now: TimeInterval) -> CursorTrailFlight.Quad? {
        guard let flight else { return nil }
        guard link == nil else { return flight.quad(at: now) }
        guard let started = shape.animation(forKey: Self.flightKey)?.beginTime, started > 0 else { return flight.start }
        return flight.quad(at: flight.began + shape.convertTime(now, from: nil) - started)
    }

    private func land() {
        link?.invalidate()
        link = nil
        flight = nil
        shape.removeAnimation(forKey: Self.flightKey)
        withoutActions {
            fill.isHidden = true
            shape.path = nil
        }
    }

    private func runOnDisplayLink(_ flight: CursorTrailFlight, from now: TimeInterval) {
        draw(flight, at: now)
        let display = displayLink(target: self, selector: #selector(tick))
        display.add(to: .main, forMode: .common)
        link = display
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        guard let flight, now - flight.began < flight.duration else { return land() }
        draw(flight, at: now)
    }

    private func draw(_ flight: CursorTrailFlight, at time: TimeInterval) {
        let outline = outline(of: flight, at: time)
        withoutActions {
            guard var toBox = place(flight, in: outline.boundingBoxOfPath) else { return }
            shape.path = outline.copy(using: &toBox)
        }
    }

    private func runInCoreAnimation(_ flight: CursorTrailFlight) {
        let count = max(1, Int((flight.duration * Self.framesPerSecond).rounded()))
        let outlines = (0..<count).map { frame in
            outline(of: flight, at: flight.began + flight.duration * Double(frame) / Double(count))
        }
        let box = outlines.reduce(CGRect.null) { $0.union($1.boundingBoxOfPath) }
        withoutActions {
            guard var toBox = place(flight, in: box) else { return }
            let flying = CAKeyframeAnimation(keyPath: "path")
            flying.calculationMode = .discrete
            flying.values = outlines.compactMap { $0.copy(using: &toBox) }
            flying.duration = flight.duration
            let landed: () -> Void = { [weak self] in
                guard let self, self.flight?.began == flight.began else { return }
                self.land()
            }
            Motion.run(completion: landed) { shape.add(flying, forKey: Self.flightKey) }
        }
    }

    // Returns the transform into the box, or nil with the trail hidden when there is nothing to draw.
    private func place(_ flight: CursorTrailFlight, in box: CGRect) -> CGAffineTransform? {
        guard box.width > 0, box.height > 0 else {
            fill.isHidden = true
            return nil
        }
        func unit(_ point: CGPoint) -> CGPoint {
            CGPoint(x: (point.x - box.minX) / box.width, y: (point.y - box.minY) / box.height)
        }
        fill.frame = box
        fill.startPoint = unit(CGPoint(x: flight.target.midX, y: flight.target.midY))
        fill.endPoint = unit(flight.start.center)
        fill.isHidden = false
        shape.frame = fill.bounds
        shape.contentsScale = window?.backingScaleFactor ?? shape.contentsScale
        return CGAffineTransform(translationX: -box.minX, y: -box.minY)
    }

    // The cursor's own cell is cut out, so the trail never covers the character under it.
    private func outline(of flight: CursorTrailFlight, at time: TimeInterval) -> CGPath {
        let quad = CGMutablePath()
        quad.addLines(between: flight.quad(at: time).corners)
        quad.closeSubpath()
        return quad.subtracting(CGPath(rect: flight.target, transform: nil))
    }

    private func withoutActions(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
