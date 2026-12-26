import AppKit

// The update dialog's answers, or the work in their place, at one height so the notes above never move.
final class UpdateDialogFooter: NSView, ThemeReapplying {
    typealias Action = UpdateDialogContent.Action

    private let skipButton = AppButton(title: Action.skip.title, variant: .quietLink)
    private let laterButton = AppButton(title: Action.later.title, variant: .link)
    private let primaryButton: ShowcaseAction
    private let failureLabel = FormErrorLabel(maximumLines: 1)
    private let spinner = Spinner()
    private let phaseLabel = NSTextField(labelWithString: "")
    private let percentLabel = NSTextField(labelWithString: "")
    private let progressBar = UpdateProgressBar()
    private let actionBar: ModalActionBar
    private let progress: NSStackView
    private var shown: UpdateDialogContent.Footer?
    private var primary = Action.update

    init(perform: @escaping (Action) -> Void) {
        var send: () -> Void = {}
        primaryButton = ShowcaseAction(Action.update.title, size: .footer) { send() }
        actionBar = ModalActionBar(leading: [skipButton, failureLabel], trailing: [laterButton, primaryButton])
        let labels = NSStackView(views: [spinner, phaseLabel, NSView(), percentLabel])
        progress = NSStackView(views: [labels, progressBar])
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        send = { [weak self] in self.map { perform($0.primary) } }
        skipButton.onTap = { perform(.skip) }
        laterButton.onTap = { perform(.later) }
        skipButton.alignsByTitle = true
        for button in [skipButton, laterButton] { button.isKeyboardFocusable = true }

        phaseLabel.font = ChromeType.font(.small)
        percentLabel.font = ChromeType.font(.small, face: .digits)
        progress.orientation = .vertical
        progress.spacing = ChromeMetrics.Spacing.s8
        for row in [labels, progressBar] {
            row.widthAnchor.constraint(equalTo: progress.widthAnchor).isActive = true
        }
        let insets = ChromeMetrics.Spacing.modalInsets
        let height = ChromeMetrics.ShowcaseAction.footer.height
        for view in [actionBar, progress] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
                view.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
                view.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }
        heightAnchor.constraint(equalToConstant: insets.top + height + insets.bottom).isActive = true
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var focusStops: [NSView] { [skipButton, laterButton, primaryButton] }

    var textButtons: [AppButton] { [skipButton, laterButton] }

    var focusedAction: Action? {
        if KeyboardFocus.isFocused(skipButton, in: window) { return .skip }
        if KeyboardFocus.isFocused(laterButton, in: window) { return .later }
        return KeyboardFocus.isFocused(primaryButton, in: window) ? primary : nil
    }

    func show(_ footer: UpdateDialogContent.Footer) {
        let old = shown
        shown = footer
        switch footer {
        case .actions(let actions, let failure): show(actions, failure: failure)
        case .progress(let work): show(work)
        }
        if let old, old.phase != footer.phase, let phase = footer.phase { announce(phase) }
    }

    private func show(_ actions: [Action], failure: String?) {
        progress.isHidden = true
        actionBar.isHidden = false
        skipButton.isHidden = !actions.contains(.skip)
        if let failure { failureLabel.show(failure) } else { failureLabel.clear() }
        primary = actions.last ?? .later
        if primaryButton.title != primary.title { primaryButton.title = primary.title }
    }

    private func show(_ work: UpdateDialogContent.Progress) {
        actionBar.isHidden = true
        progress.isHidden = false
        failureLabel.clear()
        phaseLabel.stringValue = work.phase
        percentLabel.stringValue = work.percent
        progressBar.setAccessibilityLabel(work.phase)
        progressBar.fraction = work.fraction
        showStillDot(work.fraction == nil && Motion.isReduceMotionEnabled())
    }

    // A sweep that can't move reads as measured progress. The bar turns clear, not hidden, to keep its place and VoiceOver's element.
    private func showStillDot(_ still: Bool) {
        spinner.isHidden = !still
        spinner.isSpinning = still
        progressBar.alphaValue = still ? 0 : 1
    }

    private func announce(_ phase: String) {
        guard let window, window.isVisible else { return }
        NSAccessibility.post(
            element: window, notification: .announcementRequested,
            userInfo: [.announcement: phase, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    func reapplyTheme() {
        let chrome = Theme.current.chrome
        phaseLabel.textColor = chrome.ink(.subtle)
        percentLabel.textColor = chrome.ink(.muted)
    }
}

extension UpdateDialogContent.Footer {
    // Spoken when it changes. A failure speaks for itself, through its own label.
    fileprivate var phase: String? {
        switch self {
        case .progress(let work): return work.phase
        case .actions(let actions, _): return actions.contains(.relaunch) ? "Ready to Relaunch" : nil
        }
    }
}
