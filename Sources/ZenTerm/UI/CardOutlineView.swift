import AppKit

// Fills and edges a card whose corners differ, which a layer's one `cornerRadius` cannot draw.
final class CardOutlineView: NSView {
    private let fillLayer = CAShapeLayer()
    private let edgeLayer = CAShapeLayer()

    var corners = CardCorners() { didSet { if oldValue != corners { updatePaths() } } }
    var fill: NSColor = .clear { didSet { withoutActions { fillLayer.fillColor = fill.cgColor } } }
    var edge: NSColor = .clear { didSet { withoutActions { edgeLayer.strokeColor = edge.cgColor } } }
    var edgeWidth: CGFloat = 0 {
        didSet {
            withoutActions { edgeLayer.lineWidth = edgeWidth }
            if oldValue != edgeWidth { updatePaths() }
        }
    }
    // Square corners, as the card lands flat against the window.
    var isFlat = false { didSet { if oldValue != isFlat { updatePaths() } } }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        fillLayer.fillColor = NSColor.clear.cgColor
        edgeLayer.fillColor = nil
        edgeLayer.strokeColor = NSColor.clear.cgColor
        layer?.addSublayer(fillLayer)
        layer?.addSublayer(edgeLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // Drawn over the rest of its card, so taking a hit would swallow every click in it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        updatePaths()
    }

    var edgeForTesting: (color: CGColor?, width: CGFloat) { (edgeLayer.strokeColor, edgeLayer.lineWidth) }

    func fadeFlat(to fadedFill: CGColor, duration: CFTimeInterval) {
        isFlat = true
        let rounded = corners.path(in: bounds, flipped: isFlipped)
        Motion.ease(fillLayer, keyPath: "path", to: fillLayer.path, from: rounded, duration: duration)
        Motion.ease(fillLayer, keyPath: "fillColor", to: fadedFill, duration: duration)
        Motion.ease(edgeLayer, keyPath: "lineWidth", to: CGFloat(0), duration: duration)
    }

    private func updatePaths() {
        withoutActions {
            fillLayer.frame = bounds
            edgeLayer.frame = bounds
            fillLayer.path = corners.path(in: bounds, flipped: isFlipped, square: isFlat)
            edgeLayer.path = corners.path(in: bounds, inset: edgeWidth / 2, flipped: isFlipped, square: isFlat)
        }
    }

    private func withoutActions(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
