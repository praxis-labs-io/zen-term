import AppKit

final class MachineMark: NSView, ThemeReapplying {
    private let glyph = NSImageView()

    init(symbol: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = ChromeMetrics.Radius.icon(ChromeMetrics.Height.xl)
        layer?.cornerCurve = .continuous
        glyph.translatesAutoresizingMaskIntoConstraints = false
        glyph.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: ChromeMetrics.Icon.xl, weight: .medium))
        addSubview(glyph)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: ChromeMetrics.Height.xl),
            heightAnchor.constraint(equalToConstant: ChromeMetrics.Height.xl),
            glyph.centerXAnchor.constraint(equalTo: centerXAnchor),
            glyph.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func reapplyTheme() {
        let chrome = Theme.current.chrome
        layer?.backgroundColor = chrome.fill(.active).cgColor
        glyph.contentTintColor = chrome.ink(.normal)
    }
}
