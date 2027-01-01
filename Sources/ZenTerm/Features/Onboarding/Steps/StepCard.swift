import AppKit
import ZenTermCore

// One piece of onboarding's glass, a card or the icon tile on it, with the light they share.
final class StepCard: ShadowCardView, ThemeReapplying {
    private let reach: LitGlassLight.Reach
    private let glass: LitGlassView
    // Glass that sits on this card, lit from the same place.
    private let tile: StepCard?
    // A card on its way out takes no clicks meant for the one that replaced it.
    private(set) var isLeaving = false

    init(_ reach: LitGlassLight.Reach = .card, content: NSView, tile: StepCard? = nil) {
        self.reach = reach
        glass = LitGlassView(radius: ChromeMetrics.Radius.tile, lighting: .shared(reach))
        self.tile = tile
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = ChromeMetrics.Radius.tile
        for (view, host) in [(glass as NSView, self as NSView), (content, glass)] {
            view.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                view.topAnchor.constraint(equalTo: host.topAnchor),
                view.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            ])
        }
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func reapplyTheme() {
        FloatShadow.apply(.modal, to: self)
        needsLayout = true
    }

    // A card's is pulled in at the sides, so it falls below the card and not on the one beside it.
    override func shadowOutline() -> CGPath {
        guard reach == .card, let blur = layer?.shadowRadius, bounds.width > 2 * blur else {
            return super.shadowOutline()
        }
        let radius = min(ChromeMetrics.Radius.tile, bounds.height / 2)
        return CGPath(
            roundedRect: bounds.insetBy(dx: blur, dy: 0), cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { isLeaving ? nil : super.hitTest(point) }

    var isMoving: Bool { layer.map { Motion.Steps.isMoving($0) } ?? false }

    func arrive(_ turn: Motion.Steps.Turn, order: Int) {
        if let layer { Motion.Steps.arrive(layer, turn, order: order) }
    }

    func leave(_ turn: Motion.Steps.Turn) {
        isLeaving = true
        if let layer { Motion.Steps.leave(layer, turn) }
    }

    // The light stays put while a card moves under it, so the place is read back through the card's own motion.
    func placeLight(at point: CGPoint, from view: NSView) {
        let shown = layer?.presentation()?.transform ?? CATransform3DIdentity
        let rest = convert(point, from: view)
        light(at: CGPoint(x: (rest.x - shown.m41) / shown.m11, y: (rest.y - shown.m42) / shown.m22))
    }

    private func light(at point: CGPoint) {
        glass.placeLight(at: glass.convert(point, from: self))
        if let tile { tile.light(at: tile.convert(point, from: self)) }
    }
}
