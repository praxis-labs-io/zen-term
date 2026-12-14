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

    static func reflect(_ page: PageSurface) {
        let shown = page.view.subviews.lazy.compactMap { $0 as? PageFailureView }.first
        guard let failure = page.failure else {
            guard let shown else { return }
            let heldFocus = shown.window?.firstResponder === shown.reload
            shown.removeFromSuperview()
            if heldFocus { page.focus() }
            return
        }
        let view = shown ?? PageFailureView(page)
        view.show(failure)
        if let window = view.window, let responder = window.firstResponder as? NSView,
            responder.isDescendant(of: page.view), !responder.isDescendant(of: view)
        {
            window.makeFirstResponder(view.reload.isHidden ? nil : view.reload)
        }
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
        reload.isKeyboardFocusable = true
        reload.onTap = { [weak self] in self?.page?.retryFailedLoad() }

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
        let copy = PageFailureCopy(failure)
        titleLabel.stringValue = copy.title
        messageLabel.stringValue = copy.message
        addressLabel.stringValue = failure.url.map { $0.isFileURL ? $0.path : $0.absoluteString } ?? ""
        addressLabel.isHidden = failure.url == nil
        reload.isHidden = failure.url == nil
    }

    func reapplyTheme() {
        let chrome = Theme.current.chrome
        layer?.backgroundColor = chrome.background.nsColor.cgColor
        titleLabel.textColor = chrome.ink(.normal)
        messageLabel.textColor = chrome.ink(.muted)
        addressLabel.textColor = chrome.ink(.faint)
    }
}
