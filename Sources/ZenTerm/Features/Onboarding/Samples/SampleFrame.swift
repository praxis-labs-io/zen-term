import AppKit

// The app's window as an example shows it: one lit, see-through surface with the example's parts on it.
// It clips what slides or assembles inside it, and never moves with it.
final class SampleFrame: NSView, ThemeReapplying {
    private static let radius = ChromeMetrics.Radius.surface + ChromeMetrics.windowGutter
    private static let translucency: Float = 0.7

    private let shadowView = OutsideShadowView(tier: .float, isolatesLightShadow: true)
    private let surface = LitGlassView(
        radius: radius, glow: .bottomLeft, translucency: translucency, shadesLightBackground: true)

    private let focused: Bool

    init(_ parts: [NSView], focused: Bool = false) {
        self.focused = focused
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        for part in parts { surface.addSubview(part) }
        shadowView.cornerRadius = Self.radius
        shadowView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(shadowView)
        shadowView.surround(self)
        place(surface, outset: 0)
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func reapplyTheme() {
        shadowView.reapplyTheme()
        shadowView.surround(self)
        surface.reapplyTheme()
        if focused {
            let chrome = Theme.current.chrome
            surface.layer?.backgroundColor = chrome.background.nsColor.cgColor
            surface.layer?.borderWidth = ChromeMetrics.Border.width
            surface.layer?.borderColor = chrome.accent.nsColor.cgColor
        }
    }

    private func place(_ view: NSView, outset: CGFloat) {
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -outset),
            view.trailingAnchor.constraint(equalTo: trailingAnchor, constant: outset),
            view.topAnchor.constraint(equalTo: topAnchor, constant: -outset),
            view.bottomAnchor.constraint(equalTo: bottomAnchor, constant: outset),
        ])
    }
}
