import AppKit
import PageKit

// What a web pane shows in place of its page when a load fails: why, the address, and Reload.
final class PageFailureView: NSView, ThemeReapplying {
    private let badge = IconBadge(process: .notConnected, size: .regular)
    private let titleLabel = NSTextField(labelWithString: "")
    private let messageLabel = BalancedLabel(font: ChromeType.font(.small), wrapWidth: ChromeMetrics.Modal.compact)
    private let addressLabel = NSTextField(labelWithString: "")
    private let reload = AppButton(title: "Reload", variant: .secondary)
    private weak var page: PageSurface?
    private var failure: PageFailure?

    static func reflect(_ page: PageSurface) {
        let shown = page.view.subviews.lazy.compactMap { $0 as? PageFailureView }.first
        guard let failure = page.failure else {
            shown?.removeFromSuperview()
            return
        }
        let view = shown ?? PageFailureView(page)
        view.show(failure)
    }

    private init(_ page: PageSurface) {
        self.page = page
        super.init(frame: page.view.bounds)
        autoresizingMask = [.width, .height]
        wantsLayer = true

        titleLabel.font = ChromeType.font(.title)
        titleLabel.alignment = .center
        addressLabel.font = ChromeType.font(.small, face: .mono)
        addressLabel.alignment = .center
        addressLabel.lineBreakMode = .byTruncatingMiddle
        addressLabel.maximumNumberOfLines = 1
        addressLabel.isSelectable = true
        addressLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        reload.onTap = { [weak self] in self?.reloadFailedPage() }

        let stack = NSStackView(views: [badge, titleLabel, messageLabel, addressLabel, reload])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = ChromeMetrics.Spacing.s8
        stack.setCustomSpacing(ChromeMetrics.Spacing.s12, after: badge)
        stack.setCustomSpacing(ChromeMetrics.Spacing.s16, after: addressLabel)
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: ChromeMetrics.Spacing.s16),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -ChromeMetrics.Spacing.s16),
            addressLabel.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
        ])
        page.view.addSubview(self)
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        let room = bounds.width - 2 * ChromeMetrics.Spacing.s16
        messageLabel.wrapWidth = max(0, min(ChromeMetrics.Modal.compact, room))
    }

    private func show(_ failure: PageFailure) {
        self.failure = failure
        let copy = PageFailureCopy(failure)
        titleLabel.stringValue = copy.title
        messageLabel.stringValue = copy.message
        addressLabel.stringValue = failure.url?.absoluteString ?? ""
        addressLabel.isHidden = failure.url == nil
        reload.isHidden = failure.url == nil
    }

    private func reloadFailedPage() {
        guard let page, let url = failure?.url else { return }
        page.load(url)
        Self.reflect(page)
    }

    func reapplyTheme() {
        let chrome = Theme.current.chrome
        layer?.backgroundColor = chrome.background.nsColor.cgColor
        titleLabel.textColor = chrome.ink(.normal)
        messageLabel.textColor = chrome.ink(.muted)
        addressLabel.textColor = chrome.ink(.faint)
    }
}
