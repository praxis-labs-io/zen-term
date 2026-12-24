import AppKit

// The right drawer slides in at its final width. The API split grows down from the seam.
// At phone widths the server sits below Claude so both terminals still have a readable line.
final class SampleLayout: NSView {
    private let main: PanelHostView
    private let second: PanelHostView?
    private let split: Bool
    private var stacked = false
    private var placement: [NSLayoutConstraint] = []
    private var moving: NSLayoutConstraint?
    private var landing: NSLayoutConstraint?
    private var generation = 0
    var expanded: Bool { second?.superview != nil }
    private var stacks: Bool { split || (bounds.width > 0 && bounds.width < ChromeMetrics.Sample.reflowWidth) }

    init(_ main: PanelHostView, second: PanelHostView?, stacked: Bool) {
        self.main = main
        self.second = second
        split = stacked
        super.init(frame: .zero)
        mount(main)
        NSLayoutConstraint.activate([
            main.topAnchor.constraint(equalTo: topAnchor), main.leadingAnchor.constraint(equalTo: leadingAnchor),
        ])
        place(animated: false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = frame.size != newSize
        super.setFrameSize(newSize)
        guard changed else { return }
        settle()
        if stacked != stacks { needsUpdateConstraints = true }
    }

    override func updateConstraints() {
        if stacked != stacks { place(animated: false) }
        super.updateConstraints()
    }

    func toggle() {
        guard !split, expanded else { return expand() }
        settle()
        second?.removeFromSuperview()
        main.isFocused = false
        place(animated: false)
    }

    func expand() {
        guard let second, !expanded else { return }
        mount(second)
        main.isFocused = true
        place(animated: true)
    }

    private func place(animated: Bool) {
        settle()
        NSLayoutConstraint.deactivate(placement)
        stacked = stacks
        guard let second, expanded else {
            placement = [
                main.trailingAnchor.constraint(equalTo: trailingAnchor),
                main.bottomAnchor.constraint(equalTo: bottomAnchor),
            ]
            return NSLayoutConstraint.activate(placement)
        }
        let gap = ChromeMetrics.panelGap
        let slide: CGFloat
        let edge: NSLayoutConstraint
        let end: NSLayoutConstraint
        if stacked {
            slide = (bounds.height + gap) / 2
            edge = main.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -gap)
            end = main.heightAnchor.constraint(equalTo: second.heightAnchor)
            placement = [
                main.trailingAnchor.constraint(equalTo: trailingAnchor),
                second.leadingAnchor.constraint(equalTo: leadingAnchor),
                second.trailingAnchor.constraint(equalTo: trailingAnchor),
                second.topAnchor.constraint(equalTo: main.bottomAnchor, constant: gap),
                second.bottomAnchor.constraint(equalTo: bottomAnchor),
            ]
        } else {
            let share: CGFloat = 0.45
            slide = bounds.width * share
            edge = main.trailingAnchor.constraint(equalTo: trailingAnchor)
            end = second.trailingAnchor.constraint(equalTo: trailingAnchor)
            placement = [
                main.bottomAnchor.constraint(equalTo: bottomAnchor),
                second.topAnchor.constraint(equalTo: topAnchor),
                second.bottomAnchor.constraint(equalTo: bottomAnchor),
                second.leadingAnchor.constraint(equalTo: main.trailingAnchor, constant: gap),
                second.widthAnchor.constraint(equalTo: widthAnchor, multiplier: share, constant: -gap),
            ]
        }
        placement.append(end)
        guard animated, !bounds.isEmpty, !Motion.isReduceMotionEnabled() else {
            return NSLayoutConstraint.activate(placement)
        }
        NSLayoutConstraint.activate(Array(placement.dropLast()) + [edge])
        moving = edge
        landing = end
        generation += 1
        let current = generation
        Motion.drawerSlide(
            panel: second, opening: true, parkOffset: .zero, animate: [(edge, -slide)], in: self,
            beforeSlide: { SlideClip.apply(to: self) },
            completion: { [weak self] in if self?.generation == current { self?.settle() } })
    }

    func settle() {
        guard let landing else { return }
        moving?.isActive = false
        moving = nil
        landing.isActive = true
        self.landing = nil
        SlideClip.remove(from: self)
    }

    private func mount(_ pane: NSView) {
        pane.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pane)
    }
}
