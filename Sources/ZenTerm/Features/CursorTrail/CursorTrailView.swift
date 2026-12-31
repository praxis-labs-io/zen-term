import AppKit

// Draws the trail over the whole window. It holds no layer content and runs nothing while the cursor is still.
final class CursorTrailView: NSView {
    // Core Animation keeps its frames while the main thread is busy, but costs the window server more for each one.
    enum Runner { case displayLink, coreAnimation }

    private static let stops: [Double] = [0, 0.15, 0.3, 0.5, 0.75, 1]
    private static let framesPerSecond = 120.0
    private static let flightKey = "cursorTrail.flight"

    private let fill = CAGradientLayer()
    private let shape = CAShapeLayer()
    private var flight: CursorTrailFlight?
    private var ink = CGColor.clear
    private var link: CADisplayLink?
    private var resting: CGRect?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        fill.mask = shape
        fill.isHidden = true
        fill.locations = Self.stops.map { NSNumber(value: $0) }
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
    func move(to rect: CGRect, lineHeight: CGFloat, color: NSColor, runner: Runner) {
        guard rect != resting else { return }
        let now = CACurrentMediaTime()
        let interrupted = flight.flatMap { flight in shownQuad(at: now).map { flight.handoff(of: $0, to: rect) } }
        let from = interrupted ?? resting.map(CursorTrailFlight.Quad.init)
        land()
        resting = rect
        guard let from, !Motion.isReduceMotionEnabled(), window?.occlusionState.contains(.visible) == true,
            let next = CursorTrailFlight(
                from: from, to: rect, lineHeight: lineHeight, at: now, duration: Motion.cursorTrailDuration)
        else { return }
        flight = next
        ink = color.cgColor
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
        fill.removeAnimation(forKey: Self.flightKey)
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
            guard var toBox = place(flight, at: time, in: outline.boundingBoxOfPath) else { return }
            shape.path = outline.copy(using: &toBox)
        }
    }

    private func runInCoreAnimation(_ flight: CursorTrailFlight) {
        let count = max(1, Int((flight.duration * Self.framesPerSecond).rounded()))
        let times = (0..<count).map { flight.began + flight.duration * Double($0) / Double(count) }
        let outlines = times.map { outline(of: flight, at: $0) }
        let box = outlines.reduce(CGRect.null) { $0.union($1.boundingBoxOfPath) }
        withoutActions {
            guard var toBox = place(flight, at: flight.began, in: box) else { return }
            func frames(_ keyPath: String, _ values: [Any]) -> CAKeyframeAnimation {
                let frames = CAKeyframeAnimation(keyPath: keyPath)
                frames.calculationMode = .discrete
                frames.values = values
                frames.duration = flight.duration
                return frames
            }
            let flying = frames("path", outlines.compactMap { $0.copy(using: &toBox) })
            let fades = times.map { fade(of: flight, at: $0) }
            let fading = CAAnimationGroup()
            fading.animations = [
                frames("colors", fades.map(\.colors)),
                frames("endPoint", fades.map { NSValue(point: fadeEnd(from: head(of: flight), to: $0.end, in: box)) }),
            ]
            fading.duration = flight.duration
            let landed: () -> Void = { [weak self] in
                guard let self, self.flight?.began == flight.began else { return }
                self.land()
            }
            Motion.run(completion: landed) {
                shape.add(flying, forKey: Self.flightKey)
                if flight.bluntTail(at: flight.began) != nil { fill.add(fading, forKey: Self.flightKey) }
            }
        }
    }

    // Returns the transform into the box, or nil with the trail hidden when there is nothing to draw.
    private func place(_ flight: CursorTrailFlight, at time: TimeInterval, in box: CGRect) -> CGAffineTransform? {
        guard box.width > 0, box.height > 0 else {
            fill.isHidden = true
            return nil
        }
        let fade = fade(of: flight, at: time)
        fill.frame = box
        fill.colors = fade.colors
        fill.startPoint = unit(head(of: flight), in: box)
        fill.endPoint = fadeEnd(from: head(of: flight), to: fade.end, in: box)
        fill.isHidden = false
        shape.frame = fill.bounds
        shape.contentsScale = window?.backingScaleFactor ?? shape.contentsScale
        return CGAffineTransform(translationX: -box.minX, y: -box.minY)
    }

    private func unit(_ point: CGPoint, in box: CGRect) -> CGPoint {
        CGPoint(x: (point.x - box.minX) / box.width, y: (point.y - box.minY) / box.height)
    }

    // A gradient layer measures its line in shares of its box, which slants a diagonal fade unless the box is square.
    private func fadeEnd(from head: CGPoint, to end: CGPoint, in box: CGRect) -> CGPoint {
        let along = CGVector(dx: end.x - head.x, dy: end.y - head.y)
        let scaled = CGVector(dx: along.dx * box.width, dy: along.dy * box.height)
        let share = (along.dx * along.dx + along.dy * along.dy) / (scaled.dx * scaled.dx + scaled.dy * scaled.dy)
        let start = unit(head, in: box)
        return CGPoint(x: start.x + scaled.dx * share, y: start.y + scaled.dy * share)
    }

    private func head(of flight: CursorTrailFlight) -> CGPoint {
        CGPoint(x: flight.target.midX, y: flight.target.midY)
    }

    // Fades by the square along the whole path, so where the cursor came from still shows. A blunt tail fades out as well.
    private func fade(of flight: CursorTrailFlight, at time: TimeInterval) -> (colors: [CGColor], end: CGPoint) {
        let head = head(of: flight)
        let start = flight.start.center
        let tail = flight.bluntTail(at: time)
        let end = tail ?? start
        let reach = min(1, hypot(end.x - head.x, end.y - head.y) / hypot(start.x - head.x, start.y - head.y))
        let colors = Self.stops.compactMap { stop in
            let alpha = pow(1 - stop * reach, 2) * (tail == nil ? 1 : 1 - stop * stop)
            return ink.copy(alpha: alpha)
        }
        return (colors, end)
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
