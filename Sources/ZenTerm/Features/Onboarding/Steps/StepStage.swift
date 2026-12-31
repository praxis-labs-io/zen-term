import AppKit

// Holds the pair of cards each step after the welcome shows, moves one pair out for the next, and lights them all.
final class StepStage: NSView {
    private(set) var pair: StepPair?
    private(set) var leaving: [StepPair] = []
    private var place: StepLayout?
    private var light: (x: BrandLight, y: BrandLight)?
    private var pointer: CGPoint?
    private var tracking: NSTrackingArea?
    private var link: CADisplayLink?
    private var drawnAt: CFTimeInterval?
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(followLight),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // A pair caught on its way in leaves from where it is. Without a turn the pair takes its place and nothing moves.
    func show(_ next: StepPair, _ turn: Motion.Steps.Turn?) {
        let previous = pair
        pair = next
        next.place(place ?? .smallest)
        for card in next.cards { addSubview(card) }
        needsLayout = true
        layoutSubtreeIfNeeded()
        guard let turn, let previous else {
            previous.map(remove)
            return
        }
        leaving.append(previous)
        Motion.run(
            completion: { [weak self] in self?.remove(previous) },
            { for card in previous.cards { card.leave(turn) } })
        next.arrive(turn)
        followLight()
    }

    private func remove(_ pair: StepPair) {
        leaving.removeAll { $0 === pair }
        for card in pair.cards { card.removeFromSuperview() }
    }

    override func layout() {
        super.layout()
        guard let window, !bounds.isEmpty else { return }
        let next = StepLayout(stage: bounds.size, window: window.contentView?.bounds.size ?? bounds.size)
        place = next
        pair?.place(next)
        followLight()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if let tracking { window?.contentView?.removeTrackingArea(tracking) }
        tracking = nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopLight()
            for pair in leaving { remove(pair) }
        }
        needsLayout = true
        trackPointer()
    }

    // Over the window rather than this view, so the light keeps following over the footer.
    private func trackPointer() {
        guard let host = window?.contentView else { return }
        let area = NSTrackingArea(
            rect: .zero, options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self
        )
        tracking = area
        host.addTrackingArea(area)
    }

    override func mouseMoved(with event: NSEvent) {
        pointer = convert(event.locationInWindow, from: nil)
        followLight()
    }

    override func mouseExited(with event: NSEvent) {
        pointer = nil
        followLight()
    }

    private var isMoving: Bool {
        (leaving + [pair].compactMap { $0 }).contains { $0.cards.contains(where: \.isMoving) }
    }

    private var goal: CGPoint? {
        guard let place else { return nil }
        return Motion.isReduceMotionEnabled() ? place.light : pointer ?? place.light
    }

    @objc private func followLight() {
        guard let goal, window != nil else { return }
        if light == nil || Motion.isReduceMotionEnabled() { light = (.step(at: goal.x), .step(at: goal.y)) }
        drawLight()
        guard link == nil, !isAtRest(on: goal) else { return }
        let display = displayLink(target: self, selector: #selector(tick))
        link = display
        drawnAt = nil
        display.add(to: .main, forMode: .common)
    }

    @objc private func tick() {
        guard let goal else { return stopLight() }
        let now = CACurrentMediaTime()
        let elapsed = drawnAt.map { now - $0 } ?? 0
        drawnAt = now
        light?.x.follow(goal.x, for: elapsed)
        light?.y.follow(goal.y, for: elapsed)
        drawLight()
        if isAtRest(on: goal) { stopLight() }
    }

    private func isAtRest(on goal: CGPoint) -> Bool {
        guard !isMoving, let light else { return !isMoving }
        return light.x.isSettled(on: goal.x) && light.y.isSettled(on: goal.y)
    }

    private func stopLight() {
        link?.invalidate()
        link = nil
    }

    private func drawLight() {
        guard let light else { return }
        let point = CGPoint(x: light.x.position, y: light.y.position)
        for pair in leaving + [pair].compactMap({ $0 }) {
            for card in pair.cards { card.placeLight(at: point, from: self) }
        }
    }
}

extension BrandLight {
    // Followed in points, so it counts as still once it is within a fraction of one.
    fileprivate static func step(at position: CGFloat) -> BrandLight {
        BrandLight(at: position, pull: Motion.Steps.lightPull, stillness: 0.1)
    }
}
