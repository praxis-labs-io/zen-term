import AppKit

// Clips a sample terminal's rows, and says whether the first of them has scrolled out.
final class SampleScreen: NSView {
    var onScroll: ((_ isScrolled: Bool) -> Void)?
    private let rows: NSView

    init(_ rows: NSView) {
        self.rows = rows
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        addSubview(rows)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        onScroll?(rows.frame.maxY.rounded() > bounds.maxY.rounded())
    }
}
