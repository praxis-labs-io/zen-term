import AppKit
import AppLog
import ImageIO
import TerminalKit

// An update's notes and its answers, opened from the sidebar card; it follows the offer while open.
final class UpdateNotesOverlay: ModalShell, ModalOverlay {
    typealias State = UpdateCardView.State

    private static let sectionGap = ChromeMetrics.Spacing.s16

    private static var bundledIcons: [URL: NSImage?] = [:]

    private let flow: UpdateFlow
    private let openLink: (URL) -> Void
    private let onClose: () -> Void
    private let iconBundleURL: URL
    private(set) var state: UpdateCardView.State
    private var iconLoadTask: Task<Void, Never>?

    private let header = NSStackView()
    private let icon = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let closeButton: IconButton
    private let body = NSStackView()
    private let progressBar = UpdateProgressBar()
    private let skipButton = AppButton(title: "Skip This Version", variant: .secondary)
    private let laterButton = AppButton(title: "Later", variant: .muted)
    private let primaryButton = AppButton(title: "Update", variant: .primary)
    private let footerRule = Divider()

    init(
        flow: UpdateFlow, state: UpdateCardView.State, openLink: @escaping (URL) -> Void,
        onClose: @escaping () -> Void, iconBundleURL: URL = Bundle.main.bundleURL
    ) {
        self.flow = flow
        self.state = state
        self.openLink = openLink
        self.onClose = onClose
        self.iconBundleURL = iconBundleURL
        closeButton = IconButton(symbol: "xmark", accessibilityLabel: "Close", restInk: .muted, onClick: onClose)
        super.init(width: ChromeMetrics.Modal.compact, dimsWindow: true, onCancel: onClose)
        embed(buildContent())
        render()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    isolated deinit { iconLoadTask?.cancel() }

    override var acceptsFirstResponder: Bool { true }

    func focusInitialResponder() { window?.makeFirstResponder(self) }

    func update(to newState: State) {
        guard newState != state else { return }
        if let fraction = newState.progressTick(from: state) {
            state = newState
            progressBar.fraction = fraction
            return
        }
        state = newState
        render()
    }

    // Avoids NSApp.applicationIconImage, whose IconServices XPC call blocks the main thread under load.
    @concurrent
    static func loadBundledIcon(
        in bundleURL: URL,
        read: @Sendable (URL) -> Data? = { try? Data(contentsOf: $0) }
    ) async -> CGImage? {
        guard bundleURL.pathExtension == "app" || bundleURL.pathExtension == "bundle" else { return nil }
        let iconURL = bundleURL.appendingPathComponent("Contents/Resources/AppIcon.icns")
        guard let data = read(iconURL), let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 128,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private func buildContent() -> NSView {
        if let cached = Self.bundledIcons[iconBundleURL] {
            icon.image = cached ?? BrandMark.image("origami")
        } else {
            icon.image = BrandMark.image("origami")
            if iconBundleURL.pathExtension == "app" || iconBundleURL.pathExtension == "bundle" {
                let bundleURL = iconBundleURL
                iconLoadTask = Task { [weak self] in
                    let cgImage = await Self.loadBundledIcon(in: bundleURL)
                    guard !Task.isCancelled else { return }
                    let side = ChromeMetrics.Height.xl
                    let loaded = cgImage.map { NSImage(cgImage: $0, size: NSSize(width: side, height: side)) }
                    Self.bundledIcons[bundleURL] = loaded
                    guard let self, let loaded else { return }
                    self.icon.image = loaded
                    self.icon.contentTintColor = nil
                }
            } else {
                Self.bundledIcons[iconBundleURL] = .some(nil)
            }
        }
        icon.imageScaling = .scaleProportionallyUpOrDown
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: ChromeMetrics.Height.xl),
            icon.heightAnchor.constraint(equalToConstant: ChromeMetrics.Height.xl),
        ])
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(rawValue: 1), for: .horizontal)
        for view in [icon, spacer, closeButton] { header.addArrangedSubview(view) }
        header.orientation = .horizontal
        header.alignment = .top

        titleLabel.font = ChromeType.font(.title)
        titleLabel.lineBreakMode = .byTruncatingTail

        body.orientation = .vertical
        body.alignment = .leading
        body.spacing = ChromeMetrics.Spacing.modalSectionGap
        body.edgeInsets = ChromeMetrics.Spacing.modalInsets
        body.translatesAutoresizingMaskIntoConstraints = false

        skipButton.alignsByTitle = true
        skipButton.onTap = { [weak self] in self?.answer("Skip This Version") { $0.skip() } }
        laterButton.onTap = { [weak self] in self?.answer("Later") { _ in } }
        primaryButton.onTap = { [weak self] in self?.answerPrimary() }
        let footer = ModalActionBar(leading: [skipButton], trailing: [laterButton, primaryButton])
        let footerBox = NSStackView(views: [footer])
        footerBox.edgeInsets = NSEdgeInsets(
            top: ChromeMetrics.Spacing.s12, left: ChromeMetrics.Spacing.modalInsets.left,
            bottom: ChromeMetrics.Spacing.s12, right: ChromeMetrics.Spacing.modalInsets.right)

        let page = NSStackView(views: [body, footerRule, footerBox])
        page.orientation = .vertical
        page.alignment = .leading
        page.spacing = 0
        page.translatesAutoresizingMaskIntoConstraints = false
        for view in page.arrangedSubviews {
            view.widthAnchor.constraint(equalTo: page.widthAnchor).isActive = true
        }
        return page
    }

    private func render() {
        let chrome = Theme.current.chrome
        icon.contentTintColor = icon.image?.isTemplate == true ? chrome.accent.nsColor : nil
        for arrangedSubview in body.arrangedSubviews { arrangedSubview.removeFromSuperview() }
        addFullWidth(header)
        let release = state.release
        titleLabel.stringValue = state.title
        titleLabel.textColor = chrome.ink(.normal)
        place(titleLabel, after: ChromeMetrics.Spacing.s8)

        if release?.isCritical == true {
            addStatus(symbol: "exclamationmark.triangle", role: \.warning, text: "This is a security update.")
        }
        switch state {
        case .offer, .failed: break
        case .downloading(_, let fraction), .preparing(_, let fraction): addProgress(fraction)
        case .retrying: addProgress(nil)
        case .ready:
            addStatus(symbol: "checkmark.circle", role: \.accent, text: "Ready to install. Relaunch ZenTerm to finish.")
        }

        var linkGap = Self.sectionGap
        if let notes = release?.notes, !notes.isEmpty {
            place(SectionCaption("Changes"), after: Self.sectionGap, fills: false)
            for note in notes {
                place(
                    BulletLabel(note.text, font: ChromeType.font(.body), color: chrome.ink(.subtle)),
                    after: ChromeMetrics.Spacing.s6)
            }
            linkGap = ChromeMetrics.Spacing.s12
        }
        if let url = release?.notesURL {
            let link = AppButton(title: "View Release Notes", variant: .link, arrow: .outside) { [weak self] in
                self?.openLink(url)
            }
            link.alignsByTitle = true
            place(link, after: linkGap, fills: false)
        }
        renderFooter(isCritical: release?.isCritical == true)
        needsLayout = true
    }

    private func addProgress(_ fraction: Double?) {
        progressBar.fraction = fraction
        place(progressBar, after: Self.sectionGap)
        progressBar.reapplyThemeTree()
    }

    private func renderFooter(isCritical: Bool) {
        skipButton.isHidden = isCritical
        switch state {
        case .offer:
            skipButton.isEnabled = true
            primaryButton.setTitle("Update")
            primaryButton.isEnabled = true
        case .downloading: renderBusyFooter("Downloading\u{2026}")
        case .preparing: renderBusyFooter("Preparing\u{2026}")
        case .retrying: renderBusyFooter("Checking\u{2026}")
        case .failed:
            skipButton.isHidden = true
            primaryButton.setTitle("Try Again")
            primaryButton.isEnabled = true
        case .ready:
            skipButton.isHidden = true
            primaryButton.setTitle("Relaunch")
            primaryButton.isEnabled = true
        }
    }

    private func renderBusyFooter(_ title: String) {
        skipButton.isEnabled = false
        primaryButton.setTitle(title)
        primaryButton.isEnabled = false
    }

    private func addStatus(symbol: String, role: KeyPath<ChromeTheme, TerminalColor>, text: String) {
        let chrome = Theme.current.chrome
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = ChromeType.font(.body)
        label.textColor = chrome.ink(.normal)
        let glyph = NSImageView()
        glyph.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        glyph.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: ChromeMetrics.Icon.sm, weight: .semibold)
        glyph.contentTintColor = chrome[keyPath: role].nsColor
        let row = NSStackView(views: [glyph, label])
        row.orientation = .horizontal
        row.alignment = .firstBaseline
        row.spacing = ChromeMetrics.Spacing.s8
        place(row, after: Self.sectionGap)
    }

    // The icon and title are one group; every section after it, and the link after a list, sits a gap below.
    private func place(_ view: NSView, after gap: CGFloat, fills: Bool = true) {
        if let last = body.arrangedSubviews.last { body.setCustomSpacing(gap, after: last) }
        if fills { addFullWidth(view) } else { body.addArrangedSubview(view) }
    }

    private func addFullWidth(_ view: NSView) {
        body.addArrangedSubview(view)
        view.widthAnchor.constraint(
            equalTo: body.widthAnchor,
            constant: -(ChromeMetrics.Spacing.modalInsets.left + ChromeMetrics.Spacing.modalInsets.right)
        ).isActive = true
    }

    private func answerPrimary() {
        switch state {
        case .failed: answer("Try Again") { $0.retry() }
        case .ready: answer("Relaunch") { $0.install() }
        case .offer, .downloading, .preparing, .retrying: answer("Update") { $0.install() }
        }
    }

    private func answer(_ label: String, _ choice: (UpdateFlow) -> Void) {
        guard !isDismissing else { return }
        Log.info("update notes tap: \(label)", category: .update)
        choice(flow)
        onClose()
    }

    override func reapplyTheme() {
        super.reapplyTheme()
        render()
    }

    var titleForTesting: String { titleLabel.stringValue }
    var skipButtonForTesting: AppButton { skipButton }
    var primaryButtonForTesting: AppButton { primaryButton }
}
