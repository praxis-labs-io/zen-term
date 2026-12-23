import AppKit

// The boundary around one part of an example. It clips what slides or assembles inside it, and never moves with it.
final class SampleCard: NSView, ThemeReapplying {
    init(_ parts: [NSView]) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerRadius = ChromeMetrics.Radius.tile
        layer?.borderWidth = ChromeMetrics.Border.width
        for part in parts { addSubview(part) }
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func reapplyTheme() { layer?.borderColor = Theme.current.chrome.fill(alpha: ChromeTheme.divider).cgColor }
}
