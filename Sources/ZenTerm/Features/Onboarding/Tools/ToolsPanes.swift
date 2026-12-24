import AppKit
import PaneKit

// The conversation, and Scratch beside it once docked. Both change size by layout, so their text moves by whole characters
// and never stretches. They stack where two panes side by side would be under the app's own floor.
final class ToolsPanes: NSView {
    private(set) var docked: PanelHostView?
    private let main: PanelHostView
    private let floatShadow = OutsideShadowView(tier: .float)
    private lazy var mainEdges = Edges(main, in: self)
    private var dockedEdges: Edges?
    // What is left to do when the move under way lands, or is cut short.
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

    private var halves: (main: NSRect, docked: NSRect) { Self.split(bounds, gap: ChromeMetrics.panelGap) }

    private func rest() {
        mainEdges.place(at: docked == nil ? bounds : halves.main, in: bounds)
        dockedEdges?.place(at: halves.docked, in: bounds)
    }

    // The conversation gives way to `pane`, which travels from the float's frame when it has one.
    func dock(_ pane: PanelHostView, from float: NSRect? = nil) {
        settle()
        docked = pane
        addSubview(pane)
        let edges = Edges(pane, in: self)
        dockedEdges = edges
        edges.place(at: float ?? halves.docked, in: bounds)
        if float != nil { castShadow(under: pane, appearing: false) }
        slide(mainEdges.move(to: halves.main, in: bounds) + edges.move(to: halves.docked, in: bounds))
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

    // The conversation takes back the room of a pane that closed.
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

    private func slide(
        _ sides: [(constraint: NSLayoutConstraint, to: CGFloat)], completion: @escaping () -> Void = {}
    ) {
        moves += 1
        let move = moves
        // A new set of constraints, since the animation goes on writing to the old one after a move is cut short.
        landing = { [weak self] in
            guard let self else { return }
            floatShadow.removeFromSuperview()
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
