import AppKit

// A parent's pane, and the float its helper opens in over it. The two leave together when another parent slides in.
final class AgentsLayout: NSView {
    let pane: PanelHostView
    private var float: SurfaceFloatOverlay?
    private let area = NSLayoutGuide()

    init(_ pane: PanelHostView) {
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
            area.topAnchor.constraint(equalTo: topAnchor),
            area.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // With a `home` it flies out of it, as a float does from its button.
    func open(_ next: SurfaceFloatOverlay, from home: FloatHome?) {
        close(to: nil)
        float = next
        pane.floatCoverDidChange(true)
        pane.isFocused = false
        next.mount(in: self, above: pane, covering: area)
        if let home { next.flyIn(from: home, swapping: false, resuming: nil) }
    }

    // With a `home` it flies back into it. Without one it is gone at once.
    func close(to home: FloatHome?) {
        guard let leaving = float else { return }
        float = nil
        pane.floatCoverDidChange(false)
        pane.isFocused = true
        guard let home else { return leaving.removeFromSuperview() }
        leaving.flyOut(to: home, swapping: false) { [weak leaving] in leaving?.removeFromSuperview() }
    }
}
