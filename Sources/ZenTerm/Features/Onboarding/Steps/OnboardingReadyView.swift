import AgentSetup
import AppKit

final class OnboardingReadyView: NSView, ThemeReapplying {
    private let start = NSStackView()
    private let caption = SectionCaption("Start with an agent")
    private let action = AppButton(title: "Choose…", variant: .muted)
    private let problem = EmptyStateLabel("")
    private let row = ListRow(ListRow.Content(title: "")) {}

    var focusStops: [NSView] { row.isHidden || !action.isEnabled ? [] : [action] }

    init(activate: @escaping () -> Void) {
        let rows = StepShortcut.allCases.map { StepShortcutRow($0) }
        let list = NSStackView(views: rows)
        list.orientation = .vertical
        list.spacing = 0
        for row in rows { row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true }
        let shortcuts = NSStackView(views: [SectionCaption("Shortcuts to know"), list])
        shortcuts.orientation = .vertical
        shortcuts.spacing = ChromeMetrics.Spacing.s6
        for item in shortcuts.arrangedSubviews {
            item.widthAnchor.constraint(equalTo: shortcuts.widthAnchor).isActive = true
        }
        shortcuts.isHidden = rows.allSatisfy(\.isHidden)
        start.orientation = .vertical
        start.spacing = ChromeMetrics.Spacing.s6
        for item in [caption, row, problem] {
            start.addArrangedSubview(item)
            item.widthAnchor.constraint(equalTo: start.widthAnchor).isActive = true
        }
        let piece = StepPieceView([start], legend: shortcuts)
        super.init(frame: .zero)
        addSubview(piece)
        piece.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            piece.leadingAnchor.constraint(equalTo: leadingAnchor),
            piece.trailingAnchor.constraint(equalTo: trailingAnchor),
            piece.topAnchor.constraint(equalTo: topAnchor), piece.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        action.isKeyboardFocusable = true
        action.onTap = activate
        row.accessories = [action]
        row.onChoose = { [weak action] in
            if action?.isEnabled == true { activate() }
        }
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func render(
        agent: ManagedAgent?, target: OnboardingAgentStart.Target?, enabled: Bool, retry: Bool, problem message: String?
    ) {
        let showsAction = agent != nil || retry
        caption.isHidden = !showsAction
        row.isHidden = !showsAction
        start.isHidden = !showsAction && message == nil
        problem.isHidden = message == nil
        problem.stringValue = message ?? ""
        action.isEnabled = enabled
        if retry {
            row.render(ListRow.Content(title: "Couldn't check for installed agents"))
            action.setTitle("Retry")
            action.setAccessibilityLabel("Retry checking for installed agents")
            return
        }
        guard let agent else { return }
        let title = "Start \(agent.displayName) in \(target?.name ?? "a project")"
        let subtitle = target.map { PathDisplay.abbreviatingHome($0.folder.path) } ?? "Choose the folder to open."
        row.render(
            ListRow.Content(
                title: title, subtitle: subtitle, subtitleTruncation: .byTruncatingMiddle,
                subtitleFace: target == nil ? .text : .mono, leading: .symbol("folder")))
        action.setTitle(target == nil ? "Choose…" : "Start")
        action.setAccessibilityLabel(target == nil ? "Choose a folder for \(agent.displayName)" : title)
    }

    func reapplyTheme() {
        row.layer?.backgroundColor = Theme.current.chrome.fill(alpha: ChromeTheme.settingsGroup).cgColor
    }
}
