import AppKit

// A parent's pane, and the float its helper opens in over it. The two leave together when another parent slides in.
final class AgentsLayout: NSView {
    let pane: PanelHostView
    // A press on the parent above the float's backdrop minimizes too.
    var onPressBehindFloat: (() -> Void)?
    private var float: SurfaceFloatOverlay?
    private weak var leaving: SurfaceFloatOverlay?
    private let area = NSLayoutGuide()

    // `clearance` is the top the float leaves to the notice, so its header and controls are never under it.
    init(_ pane: PanelHostView, clearance: CGFloat) {
        self.pane = pane
        super.init(frame: .zero)
        pane.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pane)
        addLayoutGuide(area)
        NSLayoutConstraint.activate([
            pane.leadingAnchor.constraint(equalTo: leadingAnchor),
            pane.trailingAnchor.constraint(equalTo: trailingAnchor),
            pane.topAnchor.constraint(equalTo: topAnchor),
            pane.bottomAnchor.constraint(equalTo: bottomAnchor),
            area.leadingAnchor.constraint(equalTo: leadingAnchor),
            area.trailingAnchor.constraint(equalTo: trailingAnchor),
            area.topAnchor.constraint(equalTo: topAnchor, constant: clearance),
            area.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // A pane lowers its veil as it joins a window with no float of its own, which a return to the step does.
    override func layout() {
        super.layout()
        if float != nil { pane.floatCoverDidChange(true) }
    }

    override func mouseDown(with event: NSEvent) {
        if float != nil { onPressBehindFloat?() }
    }

    // With a `home` it flies out of it, as a float does from its button.
    func open(_ next: SurfaceFloatOverlay, from home: FloatHome?) {
        close(to: nil)
        leaving?.removeFromSuperview()
        float = next
        pane.floatCoverDidChange(true)
        pane.isFocused = false
        next.mount(in: self, above: pane, covering: area)
        if let home { next.flyIn(from: home, swapping: false, resuming: nil) }
    }

    // With a `home` it flies back into it. Without one it is gone at once.
    func close(to home: FloatHome?) {
        guard let closing = float else { return }
        float = nil
        pane.floatCoverDidChange(false)
        pane.isFocused = true
        guard let home else { return closing.removeFromSuperview() }
        leaving = closing
        closing.flyOut(to: home, swapping: false) { [weak closing] in closing?.removeFromSuperview() }
    }
}
