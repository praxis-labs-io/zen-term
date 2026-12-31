import AppKit

// Draws the trail over the whole window. It holds no layer content and runs nothing while the cursor is still.
final class CursorTrailView: NSView {
    // Core Animation keeps its frames while the main thread is busy, but costs the window server more for each one.
    enum Runner { case displayLink, coreAnimation }
    enum Destination { case cursor, row }

    private static let stops: [Double] = [0.15, 0.3, 0.5, 0.75, 1]
    private static let framesPerSecond = 120.0
    private static let flightKey = "cursorTrail.flight"

    private let fill = CAGradientLayer()
    private let shape = CAShapeLayer()
    private var flight: CursorTrailFlight?
    private var ink = CGColor.clear
    private var destination = Destination.cursor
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
    func move(
        to rect: CGRect, color: NSColor, runner: Runner, destination: Destination = .cursor, keepsWidth: Bool = false
    ) {
        guard rect != resting else { return }
        let now = CACurrentMediaTime()
        let from = shownQuad(at: now) ?? resting.map(CursorTrailFlight.Quad.init)
        land()
        resting = rect
        guard let from, !Motion.isReduceMotionEnabled(), window?.occlusionState.contains(.visible) == true,
            let next = CursorTrailFlight(
                from: from, to: rect, at: now, duration: Motion.cursorTrailDuration, keepsWidth: keepsWidth)
        else { return }
        flight = next
        ink = color.cgColor
        self.destination = destination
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
            let fading = CAAnimationGroup()
            fading.animations = [
                frames("colors", times.map { fade(of: flight, at: $0).colors }),
                frames("locations", times.map { fade(of: flight, at: $0).locations }),
                frames("endPoint", times.map { NSValue(point: unit(fade(of: flight, at: $0).end, in: box)) }),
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
        fill.locations = fade.locations
        fill.startPoint = unit(CGPoint(x: flight.target.midX, y: flight.target.midY), in: box)
        fill.endPoint = unit(fade.end, in: box)
        fill.isHidden = false
        shape.frame = fill.bounds
        shape.contentsScale = window?.backingScaleFactor ?? shape.contentsScale
        return CGAffineTransform(translationX: -box.minX, y: -box.minY)
    }

    private func unit(_ point: CGPoint, in box: CGRect) -> CGPoint {
        CGPoint(x: (point.x - box.minX) / box.width, y: (point.y - box.minY) / box.height)
    }

    // The fifth power is the bundled shader's fade. A blunt tail fades out as well.
    // A trail to a row fades slower and starts clear, because a hard edge would not fit the row's rounded highlight.
    private func fade(
        of flight: CursorTrailFlight, at time: TimeInterval
    ) -> (colors: [CGColor], locations: [NSNumber], end: CGPoint) {
        let head = CGPoint(x: flight.target.midX, y: flight.target.midY)
        let start = flight.start.center
        let tail = flight.bluntTail(at: time)
        let end = tail ?? start
        let length = hypot(end.x - head.x, end.y - head.y)
        let reach = min(1, length / hypot(start.x - head.x, start.y - head.y))
        let isToRow = destination == .row
        let nearRow = isToRow ? min(Self.stops[0], flight.target.height / max(length, 1)) : 0
        let stops = [0, nearRow] + Self.stops
        let colors = stops.enumerated().compactMap { index, stop in
            let alpha = pow(1 - stop * reach, isToRow ? 3 : 5) * (tail == nil ? 1 : 1 - stop * stop)
            return ink.copy(alpha: isToRow && index == 0 ? 0 : alpha)
        }
        return (colors, stops.map { NSNumber(value: $0) }, end)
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
