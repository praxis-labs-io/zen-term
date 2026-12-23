import AppKit

// An example under its heading, at one size and place whatever it shows.
final class SamplePage: NSView {
    // Below the scroll area's own fit, so a short window shrinks the example before it scrolls.
    private static let yieldsToWindowHeight = NSLayoutConstraint.Priority.defaultLow - 1

    // Below the window's hold on its own size, or a wide window would shrink until the example filled it.
    private static let yieldsToWindowWidth = NSLayoutConstraint.Priority.windowSizeStayPut - 1

    init(_ title: String, subtitle: String, example: NSView) {
        super.init(frame: .zero)
        let heading = ShowcaseHeading(title, subtitle: subtitle)
        for view in [heading, example] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let inset = ChromeMetrics.Spacing.s24
        let width = example.widthAnchor.constraint(equalTo: widthAnchor, constant: -inset - inset)
        width.priority = Self.yieldsToWindowWidth
        let height = example.heightAnchor.constraint(equalToConstant: ChromeMetrics.Sample.maxHeight)
        height.priority = Self.yieldsToWindowHeight
        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: topAnchor, constant: ChromeMetrics.Spacing.s32),
            heading.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            heading.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            example.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: inset),
            example.centerXAnchor.constraint(equalTo: centerXAnchor),
            example.widthAnchor.constraint(lessThanOrEqualToConstant: ChromeMetrics.Sample.maxWidth),
            example.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -ChromeMetrics.Spacing.s16),
            width, height,
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
