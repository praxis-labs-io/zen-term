import AppKit

// The motion of one panel's contents: rows arriving as it opens, or dissolving in as another panel's dissolve out.
final class PaletteTransition {
    // A replaced panel's contents, drawn until they fade and out of reach of the pointer, the keyboard and VoiceOver.
    final class Remnant: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func performKeyEquivalent(with event: NSEvent) -> Bool { false }
        override func isAccessibilityElement() -> Bool { false }
        override func accessibilityChildren() -> [Any]? { [] }
    }

    private let card: NSView
    // Weak, so a row that a reload removes mid-arrival goes with the list that dropped it.
    private let arrivals = NSHashTable<NSView>.weakObjects()
    var arriving: [NSView] { arrivals.allObjects }
    var remnants: [Remnant] { card.subviews.compactMap { $0 as? Remnant } }

    init(in card: NSView) { self.card = card }

    func open(_ views: [NSView]) {
        track(views)
        for (order, view) in views.enumerated() { Motion.Palette.arrive(view, order: order) }
    }

    func replace(rows: [NSView], shell: [NSView]) {
        track(rows + shell)
        for view in shell { Motion.Palette.dissolveIn(view) }
        for (order, view) in rows.enumerated() {
            if Motion.style == .optimized {
                Motion.Palette.arrive(view, order: order)
            } else {
                Motion.Palette.dissolveIn(view)
            }
        }
    }

    // A panel replaced before its own arrival ends brings what was still leaving along, so nothing on screen cuts out.
    func dissolveOut(_ contents: NSView, after previous: PaletteTransition) {
        let remnant = Remnant()
        remnant.wantsLayer = true
        Self.fill(remnant, with: contents)
        for leaving in previous.remnants + [remnant] { Self.fill(card, with: leaving) }
        Motion.Palette.liftAway(remnant) { [weak remnant] in remnant?.removeFromSuperview() }
    }

    func settle() {
        for view in arriving { Motion.Palette.settle(view) }
        for remnant in remnants { remnant.removeFromSuperview() }
        arrivals.removeAllObjects()
    }

    private func track(_ views: [NSView]) {
        arrivals.removeAllObjects()
        for view in views { arrivals.add(view) }
    }

    private static func fill(_ host: NSView, with view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            view.topAnchor.constraint(equalTo: host.topAnchor),
            view.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
    }
}
