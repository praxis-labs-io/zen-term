import AppKit

// An example under its heading and over its selector, at one size and place whatever it shows. The group sits in the middle
// of the page when it fits, and at its top when it scrolls.
final class SamplePage: NSView {
    // Below the scroll area's own fit, so a short window shrinks the example before it scrolls.
    private static let yieldsToWindowHeight = NSLayoutConstraint.Priority.defaultLow - 1

    // Below the window's hold on its own size, or a wide window would shrink until the example filled it.
    private static let yieldsToWindowWidth = NSLayoutConstraint.Priority.windowSizeStayPut - 1

    // Last, so centering never adds height for the page to scroll.
    private static let yieldsToContent = yieldsToWindowHeight - 1

    private let heading: ShowcaseHeading

    var subtitle: String {
        get { heading.subtitle }
        set { heading.subtitle = newValue }
    }

    init(_ title: String, subtitle: String, example: NSView, selector: NSView? = nil) {
        heading = ShowcaseHeading(title, subtitle: subtitle)
        super.init(frame: .zero)
        for view in [heading, example, selector].compactMap({ $0 }) {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let inset = ChromeMetrics.Spacing.s24
        let width = example.widthAnchor.constraint(equalTo: widthAnchor, constant: -inset - inset)
        width.priority = Self.yieldsToWindowWidth
        let height = example.heightAnchor.constraint(equalToConstant: ChromeMetrics.Sample.maxHeight)
        height.priority = Self.yieldsToWindowHeight
        let group = NSLayoutGuide()
        addLayoutGuide(group)
        let center = group.centerYAnchor.constraint(equalTo: centerYAnchor)
        center.priority = Self.yieldsToContent
        NSLayoutConstraint.activate([
            group.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: ChromeMetrics.Spacing.s32),
            group.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -ChromeMetrics.Spacing.s16),
            heading.topAnchor.constraint(equalTo: group.topAnchor),
            heading.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            heading.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            example.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: inset),
            example.centerXAnchor.constraint(equalTo: centerXAnchor),
            example.widthAnchor.constraint(lessThanOrEqualToConstant: ChromeMetrics.Sample.maxWidth),
            (selector ?? example).bottomAnchor.constraint(equalTo: group.bottomAnchor),
            width, height, center,
        ])
        guard let selector else { return }
        NSLayoutConstraint.activate([
            selector.topAnchor.constraint(equalTo: example.bottomAnchor, constant: ChromeMetrics.Spacing.s16),
            selector.centerXAnchor.constraint(equalTo: centerXAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
