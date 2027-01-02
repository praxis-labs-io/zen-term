import AppKit
import PaneKit

final class SplitContainerView: NSView {
    typealias DragHandler = (SplitID, SplitAxis, Double) -> Void

    // Both sit below the window staying put, so neither ever grows the window: `HostWindow.sizeKeepingPaneFloors`
    // stops a resize drag at the floors instead. A ratio yields to the floors, and a nested ratio to every ratio above
    // it, so a divider being moved lands where it was put and the panes inside give way.
    private static let floorPriority = NSLayoutConstraint.Priority.windowSizeStayPut - 1
    private static let outermostRatioPriority = NSLayoutConstraint.Priority.windowSizeStayPut - 11
    private let depth: Int
    // A multiplier is immutable, so `setRatio` swaps the constraint.
    private var ratioConstraint: NSLayoutConstraint?
    private var firstChild: SplitContainerView?
    private var secondChild: SplitContainerView?
    private var secondFollowsFirst: NSLayoutConstraint?
    private var splitAxis: SplitAxis?
    private var gutter: CGFloat = 0
    private var isAnimatingIn = false
    private var splitInExtents: [NSLayoutConstraint] = []
    private var suspendGrids: ((Bool) -> Void)?
    private var dividerCenter: NSLayoutConstraint?
    private var dividerBand: NSLayoutConstraint?

    init(
        node: PaneNode, gutter: CGFloat = ChromeMetrics.panelGap,
        register: ((SplitID, SplitContainerView) -> Void)? = nil, onDrag: DragHandler? = nil,
        depth: Int = 0, leafView: (PaneID) -> NSView
    ) {
        self.depth = depth
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        build(node, gutter: gutter, register: register, onDrag: onDrag, leafView: leafView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var extent: CGFloat { splitAxis == .horizontal ? bounds.height : bounds.width }

    override func viewWillDraw() {
        super.viewWillDraw()
        (window as? HostWindow)?.paneFlights.willDraw(self)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { (window as? HostWindow)?.paneFlights.cancel(containing: self) }
        super.viewWillMove(toWindow: newWindow)
    }

    func setGutter(_ next: CGFloat) {
        guard gutter != next else { return }
        gutter = next
        secondFollowsFirst?.constant = next
        ratioConstraint?.constant = -next / 2
        dividerCenter?.constant = next / 2
        dividerBand?.constant = next
    }

    func setRatio(_ ratio: Double) {
        settleSplitIn()
        guard let firstChild, let splitAxis, let old = ratioConstraint else { return }
        old.isActive = false
        let next = makeRatioConstraint(ratio, first: firstChild, axis: splitAxis)
        next.isActive = true
        ratioConstraint = next
    }

    private func settleSplitIn() {
        guard isAnimatingIn else { return }
        isAnimatingIn = false
        defer {
            suspendGrids?(false)
            suspendGrids = nil
        }
        for splitInExtent in splitInExtents { splitInExtent.isActive = false }
        splitInExtents = []
        for child in [firstChild, secondChild] {
            child?.layer?.removeAnimation(forKey: "split.slide")
            child?.layer?.transform = CATransform3DIdentity
        }
        SlideClip.remove(from: self)
        guard let first = firstChild, let second = secondChild,
            first.superview === self, second.superview === self
        else { return }
        ratioConstraint?.isActive = true
        secondFollowsFirst?.isActive = true
    }

    func animateSplitIn(
        newLeafFirst: Bool, duration: CFTimeInterval, timing: CAMediaTimingFunction,
        suspendGrids: @escaping (Bool) -> Void = { _ in }
    ) {
        guard let first = firstChild, let second = secondChild, let axis = splitAxis,
            let ratioConstraint, let secondFollowsFirst
        else { return }
        let vertical = axis == .vertical
        let extent = vertical ? bounds.width : bounds.height
        guard extent > 1 else { return }
        isAnimatingIn = true
        suspendGrids(true)
        self.suspendGrids = suspendGrids

        let (arriving, staying) = newLeafFirst ? (first, second) : (second, first)
        let finalArriving = vertical ? arriving.bounds.width : arriving.bounds.height
        let finalStaying = vertical ? staying.bounds.width : staying.bounds.height
        let slide = finalArriving + gutter

        ratioConstraint.isActive = false
        secondFollowsFirst.isActive = false
        let stayingExtent = (vertical ? staying.widthAnchor : staying.heightAnchor).constraint(equalToConstant: extent)
        let arrivingExtent = (vertical ? arriving.widthAnchor : arriving.heightAnchor).constraint(
            equalToConstant: finalArriving)
        stayingExtent.isActive = true
        arrivingExtent.isActive = true
        splitInExtents = [stayingExtent, arrivingExtent]
        layoutSubtreeIfNeeded()

        SlideClip.apply(to: self)
        arriving.wantsLayer = true
        let keyPath = vertical ? "transform.translation.x" : "transform.translation.y"
        let from: CGFloat = vertical == newLeafFirst ? -slide : slide
        arriving.layer?.transform = CATransform3DIdentity
        let slideAnim = CABasicAnimation(keyPath: keyPath)
        slideAnim.fromValue = from
        slideAnim.toValue = 0
        slideAnim.duration = duration
        slideAnim.timingFunction = timing

        NSAnimationContext.runAnimationGroup(
            { ctx in
                ctx.duration = duration
                ctx.timingFunction = timing
                stayingExtent.animator().constant = finalStaying
                arriving.layer?.add(slideAnim, forKey: "split.slide")
            },
            completionHandler: Motion.landing { [weak self] in
                self?.settleSplitIn()
            })
    }

    // A rebuild can free this view before its animation completion runs, which would strand its grids frozen.
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if superview == nil { settleSplitIn() }
    }

    private func makeRatioConstraint(_ ratio: Double, first: NSView, axis: SplitAxis) -> NSLayoutConstraint {
        let constraint =
            axis == .vertical
            ? first.widthAnchor.constraint(
                equalTo: widthAnchor, multiplier: ratio, constant: -gutter / 2)
            : first.heightAnchor.constraint(
                equalTo: heightAnchor, multiplier: ratio, constant: -gutter / 2)
        constraint.priority = Self.outermostRatioPriority - Float(min(depth, 200))
        return constraint
    }

    private func build(
        _ node: PaneNode, gutter: CGFloat,
        register: ((SplitID, SplitContainerView) -> Void)?, onDrag: DragHandler?,
        leafView: (PaneID) -> NSView
    ) {
        switch node {
        case .leaf(let id):
            let v = leafView(id)
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
            NSLayoutConstraint.activate([
                v.leadingAnchor.constraint(equalTo: leadingAnchor),
                v.trailingAnchor.constraint(equalTo: trailingAnchor),
                v.topAnchor.constraint(equalTo: topAnchor),
                v.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
            let floors = [
                widthAnchor.constraint(greaterThanOrEqualToConstant: PaneFloor.width),
                heightAnchor.constraint(greaterThanOrEqualToConstant: PaneFloor.height),
            ]
            for floor in floors { floor.priority = Self.floorPriority }
            NSLayoutConstraint.activate(floors)

        case .split(let id, let axis, let ratio, let a, let b):
            register?(id, self)
            let first = SplitContainerView(
                node: a, gutter: gutter, register: register, onDrag: onDrag, depth: depth + 1, leafView: leafView)
            let second = SplitContainerView(
                node: b, gutter: gutter, register: register, onDrag: onDrag, depth: depth + 1, leafView: leafView)
            addSubview(first)
            addSubview(second)
            firstChild = first
            secondChild = second
            splitAxis = axis
            self.gutter = gutter
            let ratioConstraint = makeRatioConstraint(ratio, first: first, axis: axis)
            self.ratioConstraint = ratioConstraint

            let follows =
                axis == .vertical
                ? second.leadingAnchor.constraint(equalTo: first.trailingAnchor, constant: gutter)
                : second.topAnchor.constraint(equalTo: first.bottomAnchor, constant: gutter)
            secondFollowsFirst = follows
            if axis == .vertical {
                NSLayoutConstraint.activate([
                    first.leadingAnchor.constraint(equalTo: leadingAnchor),
                    first.topAnchor.constraint(equalTo: topAnchor),
                    first.bottomAnchor.constraint(equalTo: bottomAnchor),
                    second.trailingAnchor.constraint(equalTo: trailingAnchor),
                    second.topAnchor.constraint(equalTo: topAnchor),
                    second.bottomAnchor.constraint(equalTo: bottomAnchor),
                    follows,
                    ratioConstraint,
                ])
            } else {
                NSLayoutConstraint.activate([
                    first.leadingAnchor.constraint(equalTo: leadingAnchor),
                    first.trailingAnchor.constraint(equalTo: trailingAnchor),
                    first.topAnchor.constraint(equalTo: topAnchor),
                    second.leadingAnchor.constraint(equalTo: leadingAnchor),
                    second.trailingAnchor.constraint(equalTo: trailingAnchor),
                    second.bottomAnchor.constraint(equalTo: bottomAnchor),
                    follows,
                    ratioConstraint,
                ])
            }
            if let onDrag { mountDivider(id: id, axis: axis, after: first, onDrag: onDrag) }
        }
    }

    private func mountDivider(
        id: SplitID, axis: SplitAxis, after first: NSView, onDrag: @escaping DragHandler
    ) {
        let divider = SplitDivider(axis: axis) { center, extent in
            onDrag(id, axis, Double(center / extent))
        }
        addSubview(divider)
        let center: NSLayoutConstraint
        let extent: NSLayoutConstraint
        if axis == .vertical {
            center = divider.centerXAnchor.constraint(equalTo: first.trailingAnchor, constant: gutter / 2)
            extent = divider.widthAnchor.constraint(equalToConstant: gutter)
            NSLayoutConstraint.activate([
                divider.topAnchor.constraint(equalTo: topAnchor),
                divider.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        } else {
            center = divider.centerYAnchor.constraint(equalTo: first.bottomAnchor, constant: gutter / 2)
            extent = divider.heightAnchor.constraint(equalToConstant: gutter)
            NSLayoutConstraint.activate([
                divider.leadingAnchor.constraint(equalTo: leadingAnchor),
                divider.trailingAnchor.constraint(equalTo: trailingAnchor),
            ])
        }
        NSLayoutConstraint.activate([center, extent])
        dividerCenter = center
        dividerBand = extent
    }
}
