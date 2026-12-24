import AppKit
import AppLog

// One window's view of the update, from the offer to the relaunch. Closing it answers nothing and stops nothing.
final class UpdateDialog: ModalShell, ModalOverlay {
    private(set) var content: UpdateDialogContent

    private let flow: UpdateFlow
    private let openLink: (URL) -> Void
    private let onClose: () -> Void
    private let onLeave: () -> Void
    private let page = NSView()
    private let closeButton: IconButton
    private lazy var footer = UpdateDialogFooter { [weak self] in self?.perform($0) }
    private var releaseViews: [NSView] = []
    private var link: AppButton?
    private var scroll: FadingScrollView?

    init(
        flow: UpdateFlow, content: UpdateDialogContent, openLink: @escaping (URL) -> Void,
        onClose: @escaping () -> Void, onLeave: @escaping () -> Void
    ) {
        self.flow = flow
        self.content = content
        self.openLink = openLink
        self.onClose = onClose
        self.onLeave = onLeave
        closeButton = IconButton(symbol: "xmark", accessibilityLabel: "Close", restInk: .muted, onClick: onClose)
        super.init(width: ChromeMetrics.Modal.standard, dimsWindow: true, onCancel: onClose)
        yieldWidthToWindow()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilitySubrole(.dialog)
        setAccessibilityModal(true)
        buildPage()
        showRelease()
        footer.show(content.footer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var acceptsFirstResponder: Bool { true }

    func focusInitialResponder() { window?.makeFirstResponder(self) }

    // Every way a window closes its card ends here, so the entry point returns before the focus does.
    override func animateOut(completion: @escaping () -> Void) {
        super.animateOut(completion: completion)
        onLeave()
    }

    // A progress tick reaches only the footer, so the notes keep their views and their place.
    func update(to next: UpdateDialogContent) {
        guard next != content else { return }
        let focusedAction = footer.focusedAction
        let replacesRelease = next.release != content.release
        let losesLink = replacesRelease && link.map { KeyboardFocus.isFocused($0, in: window) } == true
        content = next
        if replacesRelease { showRelease() }
        footer.show(next.footer)
        let losesAction = focusedAction.map { !next.actions.contains($0) } ?? false
        if losesLink || losesAction { focus(closeButton) }
    }

    func perform(_ action: UpdateDialogContent.Action) {
        guard !isDismissing, content.actions.contains(action) else { return }
        Log.info("update dialog tap: \(action.title)", category: .update)
        switch action {
        case .skip: flow.skip()
        case .later: onClose()
        case .update: flow.install()
        case .retry: flow.retry()
        case .relaunch:
            onClose()
            flow.install()
        }
    }

    func openReleaseNotes() {
        guard let url = content.release.link else { return }
        openLink(url)
    }

    private func buildPage() {
        page.wantsLayer = true
        page.layer?.cornerRadius = ChromeMetrics.Radius.surface
        page.layer?.masksToBounds = true
        embed(page)
        closeButton.isKeyboardFocusable = true
        for button in footer.textButtons { wire(button) }
        page.addSubview(footer)
        page.addSubview(closeButton)
        let inset = ChromeMetrics.Spacing.s12
        NSLayoutConstraint.activate([
            footer.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: page.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: page.bottomAnchor),
            closeButton.topAnchor.constraint(equalTo: page.topAnchor, constant: inset),
            closeButton.trailingAnchor.constraint(equalTo: page.trailingAnchor, constant: -inset),
        ])
    }

    private func showRelease() {
        for view in releaseViews { view.removeFromSuperview() }
        let release = content.release
        setAccessibilityLabel(release.heading.title)
        link = release.link.map { _ in makeLink() }
        let hasNotes = !release.notes.isEmpty
        let header = UpdateDialogHeader(heading: release.heading, link: hasNotes ? nil : link)
        let notes = hasNotes ? makeNotes(release.notes) : nil
        scroll = notes
        releaseViews = [header] + (notes.map { [$0] } ?? [])
        for view in releaseViews {
            page.addSubview(view, positioned: .below, relativeTo: footer)
            view.leadingAnchor.constraint(equalTo: page.leadingAnchor).isActive = true
            view.trailingAnchor.constraint(equalTo: page.trailingAnchor).isActive = true
        }
        header.topAnchor.constraint(equalTo: page.topAnchor).isActive = true
        notes?.topAnchor.constraint(equalTo: header.bottomAnchor).isActive = true
        (notes ?? header).bottomAnchor.constraint(equalTo: footer.topAnchor).isActive = true
    }

    private func makeLink() -> AppButton {
        let link = AppButton(title: "View Release Notes", variant: .link, arrow: .outside) { [weak self] in
            self?.openReleaseNotes()
        }
        link.alignsByTitle = true
        link.isKeyboardFocusable = true
        wire(link)
        return link
    }

    private func makeNotes(_ notes: [ReleaseNote]) -> FadingScrollView {
        let rows = notes.map { UpdateNoteRow($0) }
        let list = NSStackView(views: rows + (link.map { [$0] } ?? []))
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = ChromeMetrics.Spacing.s16
        list.translatesAutoresizingMaskIntoConstraints = false
        for row in rows { row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true }

        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(list)
        let scroll = FadingScrollView(document: document)
        let clip = scroll.contentView
        let insets = ChromeMetrics.Spacing.modalInsets
        // Below the window's own size, so long notes scroll instead of holding a short window open.
        let fit = scroll.heightAnchor.constraint(equalTo: document.heightAnchor)
        fit.priority = .dragThatCannotResizeWindow
        NSLayoutConstraint.activate([
            list.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: insets.left),
            list.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -insets.right),
            list.topAnchor.constraint(equalTo: document.topAnchor, constant: ChromeMetrics.Spacing.s8),
            list.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -ChromeMetrics.Spacing.s8),
            document.topAnchor.constraint(equalTo: clip.topAnchor),
            document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            document.widthAnchor.constraint(equalTo: clip.widthAnchor),
            fit,
        ])
        return scroll
    }

    // `AppButton` keeps these keys to itself, where the other stops leave them to the dialog's `keyDown`.
    private func wire(_ button: AppButton) {
        button.onTab = { [weak self] in self?.moveFocus(backward: false) }
        button.onBacktab = { [weak self] in self?.moveFocus(backward: true) }
        button.onArrowUp = { [weak self] in self?.scrollNotes(by: -ChromeMetrics.Height.xl) }
        button.onArrowDown = { [weak self] in self?.scrollNotes(by: ChromeMetrics.Height.xl) }
    }

    override func keyDown(with event: NSEvent) {
        switch KeyboardFocus.key(for: event) {
        case .tab(let shift): moveFocus(backward: shift)
        case .up: scrollNotes(by: -ChromeMetrics.Height.xl)
        case .down: scrollNotes(by: ChromeMetrics.Height.xl)
        default: super.keyDown(with: event)
        }
    }

    private func moveFocus(backward: Bool) {
        guard let window else { return }
        let stops = [closeButton] + (link.map { [$0] } ?? []) + footer.focusStops
        guard let next = ShowcaseWindow.nextStop(in: stops, window: window, shift: backward) else { return }
        focus(next)
        (next as? ShowcaseAction)?.showKeyboardFocus()
        (next.enclosingScrollView as? FadingScrollView)?.reveal(next)
    }

    private func scrollNotes(by distance: CGFloat) {
        guard let scroll, let document = scroll.documentView else { return }
        let clip = scroll.contentView
        let end = max(0, document.frame.height - clip.bounds.height)
        clip.scroll(to: NSPoint(x: 0, y: min(max(0, clip.bounds.minY + distance), end)))
        scroll.reflectScrolledClipView(clip)
    }
}
