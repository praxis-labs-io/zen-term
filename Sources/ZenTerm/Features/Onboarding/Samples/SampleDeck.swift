import AppKit

// Where an example's panes sit. A new layout slides in over the old one, and nothing outside it moves.
final class SampleDeck: NSView {
    private(set) var layout: NSView?
    private var leaving: NSView?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ next: NSView, from edge: WindowController.SlideEdge? = nil) {
        settle()
        let outgoing = layout
        layout = next
        next.wantsLayer = true
        next.translatesAutoresizingMaskIntoConstraints = false
        addSubview(next)
        NSLayoutConstraint.activate([
            next.leadingAnchor.constraint(equalTo: leadingAnchor),
            next.trailingAnchor.constraint(equalTo: trailingAnchor),
            next.topAnchor.constraint(equalTo: topAnchor),
            next.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        guard let edge, let outgoing else {
            outgoing?.removeFromSuperview()
            return
        }
        leaving = outgoing
        layer?.masksToBounds = true
        outgoing.setAccessibilityHidden(true)
        layoutSubtreeIfNeeded()
        Motion.slideSwap(incoming: next, outgoing: outgoing, offset: offset(from: edge)) { [weak self, weak outgoing] in
            guard let self, let outgoing, leaving === outgoing else { return }
            settle()
        }
    }

    func settle() {
        leaving?.removeFromSuperview()
        leaving = nil
        layer?.masksToBounds = false
        if let layer = layout?.layer { Motion.cancel(layer, keyPath: "transform.translation") }
    }

    private func offset(from edge: WindowController.SlideEdge) -> CGVector {
        let width = bounds.width + ChromeMetrics.panelGap
        let height = bounds.height + ChromeMetrics.panelGap
        return switch edge {
        case .fromRight: CGVector(dx: width, dy: 0)
        case .fromLeft: CGVector(dx: -width, dy: 0)
        case .fromBottom: CGVector(dx: 0, dy: -height)
        case .fromTop: CGVector(dx: 0, dy: height)
        }
    }
}
