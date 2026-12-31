import AppKit
import PageKit
import ZenTermCore

// What a page's pane shows when a load fails: why, and Show in Finder for a file gone from its folder.
final class PageFailureView: NSView, ThemeReapplying {
    private let badge = IconBadge(process: .notConnected, size: .regular)
    private let titleLabel = NSTextField(labelWithString: "")
    private let messageLabel = BalancedLabel(
        font: ChromeType.font(.small), wrapWidth: ChromeMetrics.PaneState.messageWidth)
    private let showInFinder = AppButton(title: "Show in Finder", variant: .secondary)
    private let stack = NSStackView()
    private weak var page: PageSurface?
    private var folder: URL?

    static func reflect(_ page: PageSurface) {
        let shown = page.view.subviews.lazy.compactMap { $0 as? PageFailureView }.first
        guard let failure = page.failure else {
            guard let shown else { return }
            let heldFocus = shown.window?.firstResponder === shown.showInFinder
            shown.removeFromSuperview()
            if heldFocus { page.focus() }
            return
        }
        let view = shown ?? PageFailureView(page)
        view.show(failure, local: page.tunnel == nil)
        if let window = view.window, let responder = window.firstResponder as? NSView,
            responder.isDescendant(of: page.view), !responder.isDescendant(of: view)
        {
            window.makeFirstResponder(view.showInFinder.isHidden ? nil : view.showInFinder)
        }
    }

    private init(_ page: PageSurface) {
        self.page = page
        super.init(frame: page.view.bounds)
        autoresizingMask = [.width, .height]
        wantsLayer = true

        titleLabel.font = ChromeType.font(.title)
        titleLabel.alignment = .center
        showInFinder.isKeyboardFocusable = true
        showInFinder.onTap = { [weak self] in
            guard let folder = self?.folder else { return }
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder.path)
        }

        for view in [badge, titleLabel, messageLabel, showInFinder] { stack.addArrangedSubview(view) }
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = ChromeMetrics.Spacing.s8
        stack.setCustomSpacing(ChromeMetrics.Spacing.s12, after: badge)
        stack.setCustomSpacing(ChromeMetrics.Spacing.s16, after: messageLabel)
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: ChromeMetrics.Spacing.s16),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -ChromeMetrics.Spacing.s16),
        ])
        page.view.addSubview(self)
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        let room = bounds.width - 2 * ChromeMetrics.Spacing.s16
        messageLabel.wrapWidth = max(0, min(ChromeMetrics.PaneState.messageWidth, room))
        hideBadgeWhenShort()
    }

    private func hideBadgeWhenShort() {
        let badgeRoom = badge.fittingSize.height + ChromeMetrics.Spacing.s12
        let fullHeight = stack.fittingSize.height + (badge.isHidden ? badgeRoom : 0)
        let isShort = fullHeight > bounds.height
        if badge.isHidden != isShort { badge.isHidden = isShort }
    }

    private func show(_ failure: PageFailure, local: Bool) {
        let copy = PageFailureCopy(failure)
        titleLabel.stringValue = copy.title
        messageLabel.stringValue = copy.message
        badge.show(Self.badge(for: failure.missing), animated: false)
        folder = nil
        showInFinder.isHidden = true
        guard failure.missing == .file, local, let folder = failure.url?.deletingLastPathComponent() else { return }
        Task { [weak self] in
            guard await Self.exists(folder), let self, self.page?.failure == failure else { return }
            self.folder = folder
            self.showInFinder.isHidden = false
        }
    }

    // A served folder deleted after it was served answers 404 too, and Finder has nothing to show for it.
    @concurrent private static func exists(_ folder: URL) async -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder) && isFolder.boolValue
    }

    private static func badge(for missing: PageFailure.Missing?) -> ProcessIcon {
        switch missing {
        case .file?: .missingFile
        case .folder?: .missingFolder
        case .machine?, nil: .notConnected
        }
    }

    func reapplyTheme() {
        let chrome = Theme.current.chrome
        layer?.backgroundColor = chrome.background.nsColor.cgColor
        titleLabel.textColor = chrome.ink(.normal)
        messageLabel.textColor = chrome.ink(.muted)
    }
}
