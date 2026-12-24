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

    private weak var tour: SampleTour?
    private weak var demo: NSView?
    private weak var selector: NSView?
    private lazy var visibility = SampleVisibility(of: demo ?? self) { [weak self] in
        self?.tour?.hold(.hidden, !$0)
    }
    private var area: NSTrackingArea?

    func pause(_ tour: SampleTour) { self.tour = tour }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didUpdateNotification, object: nil)
        guard tour != nil, let window else { return }
        visibility.attach()
        NotificationCenter.default.addObserver(
            self, selector: #selector(updateFocus), name: NSWindow.didUpdateNotification, object: window)
    }

    @objc private func updateFocus() {
        guard let first = window?.firstResponder as? NSView else { return tour?.hold(.focus, false) ?? () }
        tour?.hold(.focus, first.isDescendant(of: self))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard let tour, let window, let demo else { return }
        visibility.refresh()
        if let area { removeTrackingArea(area) }
        let zone = demo.frame.union(selector?.frame ?? demo.frame).intersection(visibleRect)
        guard !zone.isEmpty else { return tour.hold(.pointer, false) }
        let area = NSTrackingArea(rect: zone, options: [.mouseEnteredAndExited, .activeAlways], owner: self)
        addTrackingArea(area)
        self.area = area
        tour.hold(.pointer, zone.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)))
    }

    override func mouseEntered(with event: NSEvent) { tour?.hold(.pointer, true) }
    override func mouseExited(with event: NSEvent) { tour?.hold(.pointer, false) }

    convenience init(_ title: String, subtitle: String, example: NSView, selector: NSView? = nil) {
        self.init(heading: ShowcaseHeading(title, subtitle: subtitle), example: example, selector: selector)
    }

    init(heading: NSView, example: NSView, selector: NSView?) {
        super.init(frame: .zero)
        demo = example
        self.selector = selector
        for view in [heading, example, selector].compactMap({ $0 }) {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        heading.wantsLayer = true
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
            example.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: ChromeMetrics.Spacing.s32),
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
