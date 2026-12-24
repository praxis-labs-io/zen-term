import AppKit

// The figure Claude Code prints beside its version, in half cells of the terminal's grid.
final class SampleMascot: NSView, ThemeReapplying {
    private static let rows = [
        "  #############  ",
        "  ## ####### ##  ",
        "#################",
        "  #############  ",
        "  # #       # #  ",
    ]
    private let figure = CAShapeLayer()
    private let pixel: NSSize

    init(cell: NSSize) {
        pixel = NSSize(width: cell.width / 2, height: cell.height / 2)
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        let path = CGMutablePath()
        for (row, pixels) in Self.rows.enumerated() {
            for (column, mark) in pixels.enumerated() where mark == "#" {
                path.addRect(
                    CGRect(
                        x: CGFloat(column) * pixel.width, y: CGFloat(row) * pixel.height, width: pixel.width,
                        height: pixel.height))
            }
        }
        figure.path = path
        layer?.addSublayer(figure)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: CGFloat(Self.rows[0].count) * pixel.width),
            heightAnchor.constraint(equalToConstant: CGFloat(Self.rows.count) * pixel.height),
        ])
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    func reapplyTheme() { figure.fillColor = Theme.current.terminal.ansi[9].nsColor.cgColor }
}
