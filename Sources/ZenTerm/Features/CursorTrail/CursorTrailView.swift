import AppKit

// Draws the trail over the whole window. It holds no layer content and no display link while the cursor is still.
final class CursorTrailView: NSView {
    // The fade from the cursor back along its path, close to the fifth power the bundled shader fades by.
    private static let fade: [(location: Double, alpha: CGFloat)] = [
        (0, 1), (0.15, 0.44), (0.3, 0.17), (0.5, 0.03), (1, 0),
    ]

    private let fill = CAGradientLayer()
    private let shape = CAShapeLayer()
    private var link: CADisplayLink?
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
        let from = flight?.quad(at: now) ?? resting.map(CursorTrailFlight.Quad.init)
        resting = rect
        guard let from, !Motion.isReduceMotionEnabled(), window?.occlusionState.contains(.visible) == true,
            let next = CursorTrailFlight(from: from, to: rect, at: now, duration: Motion.cursorTrailDuration)
        else { return land() }
        flight = next
        let ink = color.cgColor
        fill.colors = Self.fade.compactMap { ink.copy(alpha: $0.alpha) }
        render(next, at: now)
        guard link == nil else { return }
        let display = displayLink(target: self, selector: #selector(tick))
        display.add(to: .main, forMode: .common)
        link = display
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        guard let flight, !flight.isOver(at: now) else { return land() }
        render(flight, at: now)
    }

    private func land() {
        link?.invalidate()
        link = nil
        flight = nil
        withoutActions {
            fill.isHidden = true
            shape.path = nil
        }
    }

    // The cursor's own cell is cut out, so the trail never covers the character under it.
    private func render(_ flight: CursorTrailFlight, at time: TimeInterval) {
        let quad = CGMutablePath()
        quad.addLines(between: flight.quad(at: time).corners)
        quad.closeSubpath()
        let trail = quad.subtracting(CGPath(rect: flight.target, transform: nil))
        let box = trail.boundingBoxOfPath
        withoutActions {
            guard !trail.isEmpty, box.width > 0, box.height > 0 else {
                fill.isHidden = true
                return
            }
            func unit(_ point: CGPoint) -> CGPoint {
                CGPoint(x: (point.x - box.minX) / box.width, y: (point.y - box.minY) / box.height)
            }
            var toBox = CGAffineTransform(translationX: -box.minX, y: -box.minY)
            fill.frame = box
            fill.startPoint = unit(CGPoint(x: flight.target.midX, y: flight.target.midY))
            fill.endPoint = unit(flight.start.center)
            shape.frame = fill.bounds
            shape.contentsScale = window?.backingScaleFactor ?? shape.contentsScale
            shape.path = trail.copy(using: &toBox)
            fill.isHidden = false
        }
    }

    private func withoutActions(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
