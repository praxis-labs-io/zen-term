import AppKit
import AppLog
import TerminalKit

// An update's notes and its answers, opened from the sidebar card; it follows the offer while open.
final class UpdateNotesOverlay: ModalShell, ModalOverlay {
    typealias State = UpdateCardView.State

    static let width: CGFloat = 400
    private static let sectionGap = ChromeMetrics.Spacing.s16

    private let flow: UpdateFlow
    private let openLink: (URL) -> Void
    private let onClose: () -> Void
    private(set) var state: UpdateCardView.State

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
        onClose: @escaping () -> Void
    ) {
        self.flow = flow
        self.state = state
        self.openLink = openLink
        self.onClose = onClose
        closeButton = IconButton(symbol: "xmark", accessibilityLabel: "Close", restInk: .muted, onClick: onClose)
        super.init(width: Self.width, dimsWindow: true, onCancel: onClose)
        embed(buildContent())
        render()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var acceptsFirstResponder: Bool { true }

    func focusInitialResponder() { window?.makeFirstResponder(self) }

    func update(to newState: State) {
        guard newState != state else { return }
        if case .downloading(let old, _) = state, case .downloading(let new, let fraction) = newState, old == new {
            state = newState
            progressBar.fraction = fraction
            return
        }
        state = newState
        render()
    }

    private func buildContent() -> NSView {
        icon.image = NSApp.applicationIconImage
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
        laterButton.onTap = { [weak self] in self?.answer("Later") { $0.later() } }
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
        body.arrangedSubviews.forEach { $0.removeFromSuperview() }
        addFullWidth(header)
        let release = state.release
        titleLabel.stringValue = "ZenTerm \(release?.version ?? AppVersion.current)"
        titleLabel.textColor = chrome.ink(.normal)
        place(titleLabel, after: ChromeMetrics.Spacing.s8)

        if release?.isCritical == true {
            addStatus(symbol: "exclamationmark.triangle", role: \.warning, text: "This is a security update.")
        }
        switch state {
        case .offer: break
        case .checking: addStatus(text: "Checking\u{2026}")
        case .downloading(_, let fraction):
            progressBar.fraction = fraction
            place(progressBar, after: Self.sectionGap)
            progressBar.reapplyThemeTree()
        case .ready:
            addStatus(symbol: "checkmark.circle", role: \.accent, text: "Ready to install. Relaunch ZenTerm to finish.")
        }

        var linkGap = Self.sectionGap
        if let notes = release?.notes, !notes.isEmpty {
            place(SectionCaption("Changes"), after: Self.sectionGap, fills: false)
            for note in notes {
                place(
                    BulletLabel(note, font: ChromeType.font(.body), color: chrome.ink(.subtle)),
                    after: ChromeMetrics.Spacing.s6)
            }
            linkGap = ChromeMetrics.Spacing.s12
        }
        if let url = release?.notesURL {
            let link = AppButton(title: "View on GitHub", variant: .link, arrow: .outside) { [weak self] in
                self?.openLink(url)
            }
            link.alignsByTitle = true
            place(link, after: linkGap, fills: false)
        }
        renderFooter(isCritical: release?.isCritical == true)
        needsLayout = true
    }

    private func renderFooter(isCritical: Bool) {
        skipButton.isHidden = isCritical
        switch state {
        case .offer:
            skipButton.isEnabled = true
            primaryButton.setTitle("Update")
            primaryButton.isEnabled = true
        case .checking:
            skipButton.isEnabled = false
            primaryButton.setTitle("Checking\u{2026}")
            primaryButton.isEnabled = false
        case .downloading:
            skipButton.isEnabled = false
            primaryButton.setTitle("Downloading\u{2026}")
            primaryButton.isEnabled = false
        case .ready:
            skipButton.isHidden = true
            primaryButton.setTitle("Relaunch")
            primaryButton.isEnabled = true
        }
    }

    private func addStatus(symbol: String? = nil, role: KeyPath<ChromeTheme, TerminalColor>? = nil, text: String) {
        let chrome = Theme.current.chrome
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = ChromeType.font(.body)
        label.textColor = chrome.ink(.normal)
        var views: [NSView] = [label]
        if let symbol, let role {
            let glyph = NSImageView()
            glyph.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            glyph.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: ChromeMetrics.Icon.sm, weight: .semibold)
            glyph.contentTintColor = chrome[keyPath: role].nsColor
            views.insert(glyph, at: 0)
        }
        let row = NSStackView(views: views)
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
        if case .ready = state {
            answer("Relaunch") { $0.relaunch() }
        } else {
            answer("Update") { $0.install() }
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
    var laterButtonForTesting: AppButton { laterButton }
    var primaryButtonForTesting: AppButton { primaryButton }
    var closeButtonForTesting: IconButton { closeButton }
}
