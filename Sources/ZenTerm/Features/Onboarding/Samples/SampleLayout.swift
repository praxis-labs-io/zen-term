import AppKit

// One pane, and the bottom drawer that can open under it. The drawer is taller, for a server's startup lines.
final class SampleLayout: NSView {
    private static let drawerShare: CGFloat = 0.52

    private let main: PanelHostView
    private let drawer: PanelHostView?
    private var mainBottom: NSLayoutConstraint

    init(_ main: PanelHostView, drawer: PanelHostView? = nil) {
        self.main = main
        self.drawer = drawer
        mainBottom = NSLayoutConstraint()
        super.init(frame: .zero)
        mount(main)
        mainBottom = main.bottomAnchor.constraint(equalTo: bottomAnchor)
        NSLayoutConstraint.activate([main.topAnchor.constraint(equalTo: topAnchor), mainBottom])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // Slides the drawer up as the pane over it gives way. Before the layout is on screen, the drawer is there at once.
    func openDrawer() {
        guard let drawer, drawer.superview == nil else { return }
        let slide = bounds.height * Self.drawerShare
        mount(drawer)
        main.isFocused = true
        NSLayoutConstraint.activate([
            drawer.bottomAnchor.constraint(equalTo: bottomAnchor),
            drawer.heightAnchor.constraint(
                equalTo: heightAnchor, multiplier: Self.drawerShare, constant: -ChromeMetrics.panelGap),
        ])
        guard slide > 0, !Motion.isReduceMotionEnabled() else { return settle() }
        Motion.drawerSlide(
            panel: drawer, opening: true, parkOffset: CGVector(dx: 0, dy: -slide), animate: [(mainBottom, -slide)],
            in: self, beforeSlide: { SlideClip.apply(to: self) }, completion: { [weak self] in self?.settle() })
    }

    func settle() {
        guard let drawer, drawer.superview != nil else { return }
        mainBottom.isActive = false
        mainBottom = main.bottomAnchor.constraint(equalTo: drawer.topAnchor, constant: -ChromeMetrics.panelGap)
        mainBottom.isActive = true
        Motion.cancelDrawerSlide(drawer)
        SlideClip.remove(from: self)
    }

    private func mount(_ pane: NSView) {
        pane.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pane)
        NSLayoutConstraint.activate([
            pane.leadingAnchor.constraint(equalTo: leadingAnchor),
            pane.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }
}
