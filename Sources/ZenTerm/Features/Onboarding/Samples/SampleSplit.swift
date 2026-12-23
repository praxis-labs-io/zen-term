import AppKit

// One pane, or two stacked. The lower one is taller, for a server's startup lines.
final class SampleSplit: NSView {
    private static let firstShare: CGFloat = 0.48

    init(_ panes: [NSView]) {
        super.init(frame: .zero)
        var above: NSView?
        for pane in panes {
            pane.translatesAutoresizingMaskIntoConstraints = false
            addSubview(pane)
            NSLayoutConstraint.activate([
                pane.leadingAnchor.constraint(equalTo: leadingAnchor),
                pane.trailingAnchor.constraint(equalTo: trailingAnchor),
                pane.topAnchor.constraint(
                    equalTo: above?.bottomAnchor ?? topAnchor, constant: above == nil ? 0 : ChromeMetrics.panelGap),
            ])
            above = pane
        }
        above?.bottomAnchor.constraint(equalTo: bottomAnchor).isActive = true
        if panes.count > 1 {
            panes[0].heightAnchor.constraint(equalTo: heightAnchor, multiplier: Self.firstShare).isActive = true
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
