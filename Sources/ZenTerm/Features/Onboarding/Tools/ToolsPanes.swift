import AppKit
import PaneKit

// The conversation, and Scratch beside it once docked. Both change size by layout, so their text never stretches.
final class ToolsPanes: NSView {
    private(set) var docked: PanelHostView?
    private let main: PanelHostView
    private let floatShadow = OutsideShadowView(tier: .float)
    private lazy var mainEdges = Edges(main, in: self)
    private var dockedEdges: Edges?
    private var landing: (() -> Void)?
    private var moves = 0

    private struct Edges {
        private let sides: [NSLayoutConstraint]

        init(_ view: NSView, in parent: NSView) {
            view.translatesAutoresizingMaskIntoConstraints = false
            sides = [
                view.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
                parent.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                view.topAnchor.constraint(equalTo: parent.topAnchor),
                parent.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ]
            NSLayoutConstraint.activate(sides)
        }

        func move(to frame: NSRect, in bounds: NSRect) -> [(constraint: NSLayoutConstraint, to: CGFloat)] {
            let insets = [
                frame.minX, bounds.width - frame.maxX, frame.minY, bounds.height - frame.maxY,
            ]
            return zip(sides, insets).map { ($0, $1) }
        }

        func place(at frame: NSRect, in bounds: NSRect) {
            for side in move(to: frame, in: bounds) { side.constraint.constant = side.to }
        }

        func remove() { NSLayoutConstraint.deactivate(sides) }
    }

    init(_ main: PanelHostView) {
        self.main = main
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        floatShadow.outset = FloatShadow.Tier.float.reach
        floatShadow.cornerRadius = ChromeMetrics.Radius.surface
        floatShadow.translatesAutoresizingMaskIntoConstraints = false
        floatShadow.wantsLayer = true
        addSubview(main)
        rest()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    // A move under way was measured for the old size, so it lands first.
    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        guard changed else { return }
        settle()
        rest()
    }

    static func split(_ bounds: NSRect, gap: CGFloat) -> (main: NSRect, docked: NSRect) {
        let sideBySide = PaneFloor.hasRoomToSplit(width: bounds.width, height: bounds.height, on: .vertical, gap: gap)
        let edge: CGRectEdge = sideBySide ? .minXEdge : .minYEdge
        let extent = max(0, ((sideBySide ? bounds.width : bounds.height) - gap) / 2).rounded(.down)
        let (main, rest) = bounds.divided(atDistance: extent, from: edge)
        return (main, rest.divided(atDistance: gap, from: edge).remainder)
    }

    // One gap past the edge its half touches, so the pane and the conversation travel as far and the gap between them holds.
    static func entrance(of docked: NSRect, in bounds: NSRect, gap: CGFloat) -> NSRect {
        docked.minX > bounds.minX
            ? docked.offsetBy(dx: bounds.maxX + gap - docked.minX, dy: 0)
            : docked.offsetBy(dx: 0, dy: bounds.maxY + gap - docked.minY)
    }

    private var halves: (main: NSRect, docked: NSRect) { Self.split(bounds, gap: ChromeMetrics.panelGap) }

    private func rest() {
        mainEdges.place(at: docked == nil ? bounds : halves.main, in: bounds)
        dockedEdges?.place(at: halves.docked, in: bounds)
    }

    // A stacked pane rises behind the tab strip, which would show it, so that slide clips here.
    func dock(_ pane: PanelHostView, from float: NSRect? = nil, completion: @escaping () -> Void = {}) {
        settle()
        docked = pane
        addSubview(pane)
        let edges = Edges(pane, in: self)
        dockedEdges = edges
        let entrance = Self.entrance(of: halves.docked, in: bounds, gap: ChromeMetrics.panelGap)
        edges.place(at: float ?? entrance, in: bounds)
        if float == nil {
            clipsToBounds = entrance.minY > bounds.minY
        } else {
            castShadow(under: pane, appearing: false)
        }
        slide(
            mainEdges.move(to: halves.main, in: bounds) + edges.move(to: halves.docked, in: bounds),
            completion: completion)
    }

    // Takes the docked pane to the float's frame, where `completion` puts the float in its place.
    func undock(to float: NSRect, completion: @escaping () -> Void) {
        settle()
        guard let docked, let dockedEdges else { return completion() }
        docked.isFocused = false
        castShadow(under: docked, appearing: true)
        slide(mainEdges.move(to: bounds, in: bounds) + dockedEdges.move(to: float, in: bounds)) { [weak self] in
            self?.removeDocked()
            completion()
        }
    }

    func closeDocked() {
        settle()
        guard docked != nil else { return }
        removeDocked()
        slide(mainEdges.move(to: bounds, in: bounds))
    }

    private func removeDocked() {
        docked?.removeFromSuperview()
        docked = nil
        dockedEdges = nil
    }

    // Lands the move under way at once, so the next one starts from a settled layout.
    func settle() {
        guard let landing else { return }
        self.landing = nil
        landing()
    }

    // Landing replaces the constraints, since the animation goes on writing to the old ones after a move is cut short.
    private func slide(
        _ sides: [(constraint: NSLayoutConstraint, to: CGFloat)], completion: @escaping () -> Void = {}
    ) {
        moves += 1
        let move = moves
        landing = { [weak self] in
            guard let self else { return }
            floatShadow.removeFromSuperview()
            clipsToBounds = false
            completion()
            mainEdges.remove()
            mainEdges = Edges(main, in: self)
            if let docked {
                dockedEdges?.remove()
                dockedEdges = Edges(docked, in: self)
            }
            rest()
        }
        guard !Motion.isReduceMotionEnabled(), window != nil else { return settle() }
        Motion.drawerSlide(
            panel: main, opening: true, parkOffset: .zero, animate: sides, in: self, beforeSlide: {},
            completion: { [weak self] in if self?.moves == move { self?.settle() } })
    }

    private func castShadow(under pane: NSView, appearing: Bool) {
        let reach = floatShadow.outset
        addSubview(floatShadow, positioned: .below, relativeTo: pane)
        NSLayoutConstraint.activate([
            floatShadow.leadingAnchor.constraint(equalTo: pane.leadingAnchor, constant: -reach),
            floatShadow.trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: reach),
            floatShadow.topAnchor.constraint(equalTo: pane.topAnchor, constant: -reach),
            floatShadow.bottomAnchor.constraint(equalTo: pane.bottomAnchor, constant: reach),
        ])
        floatShadow.layer?.opacity = appearing ? 0 : 1
        Motion.fade(floatShadow, to: appearing ? 1 : 0)
    }
}
