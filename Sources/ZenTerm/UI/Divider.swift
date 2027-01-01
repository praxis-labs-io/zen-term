import AppKit
import ZenTermCore

final class Divider: NSView, ThemeReapplying {
    enum Orientation {
        case horizontal
        case vertical
    }

    enum Strength {
        case hairline
        case divider
    }

    private let strength: Strength

    init(_ orientation: Orientation = .horizontal, strength: Strength = .hairline) {
        self.strength = strength
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        let thickness = orientation == .horizontal ? heightAnchor : widthAnchor
        thickness.constraint(equalToConstant: ChromeMetrics.Border.width).isActive = true
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func reapplyTheme() {
        let fill: StructuralFill = strength == .hairline ? .hairline : .divider
        layer?.backgroundColor = Theme.current.chrome.structural(fill).cgColor
    }
}
