import AppKit

// The rows of a sample terminal that fit. It scrolls by whole rows and follows the last one, as a terminal does, and
// its rows never push the pane around it.
final class SampleViewport: NSView {
    // Below the example's own height, so rows that outgrow the pane scroll and do not stretch it.
    private static let restsAtTop = NSLayoutConstraint.Priority.fittingSizeCompression

    var onScroll: ((Bool) -> Void)? {
        get { screen.onScroll }
        set { screen.onScroll = newValue }
    }

    private let screen: SampleScreen
    private let screenHeight: NSLayoutConstraint

    init(_ rows: NSView) {
        screen = SampleScreen(rows)
        screenHeight = screen.heightAnchor.constraint(equalToConstant: 0)
        super.init(frame: .zero)
        addSubview(screen)
        let top = rows.topAnchor.constraint(equalTo: screen.topAnchor)
        top.priority = Self.restsAtTop
        for view in [self, screen, rows] { view.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            screen.topAnchor.constraint(equalTo: topAnchor),
            screen.leadingAnchor.constraint(equalTo: leadingAnchor),
            screen.trailingAnchor.constraint(equalTo: trailingAnchor),
            rows.leadingAnchor.constraint(equalTo: screen.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: screen.trailingAnchor),
            rows.bottomAnchor.constraint(lessThanOrEqualTo: screen.bottomAnchor),
            screenHeight, top,
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        fitRows()
    }

    func fitRows() {
        let row = SampleText.cellSize.height
        screenHeight.constant = max(0, (frame.height / row).rounded(.down) * row)
    }
}
