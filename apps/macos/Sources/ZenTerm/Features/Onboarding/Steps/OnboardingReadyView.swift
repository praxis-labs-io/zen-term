import AgentSetup
import AppKit

final class OnboardingReadyView: NSView {
    private struct Choice {
        let row = StepRow(ListRow.Content(title: "")) {}
        let action = AppButton(title: "", variant: .muted)

        init(activate: @escaping () -> Void) {
            action.isKeyboardFocusable = true
            action.onTap = activate
            row.accessories = [action]
            row.onChoose = { [weak action] in
                if action?.isEnabled == true { activate() }
            }
        }

        func render(_ content: ListRow.Content, action title: String, label: String) {
            row.render(content)
            action.setTitle(title)
            action.setAccessibilityLabel(label)
        }
    }

    private let stack = NSStackView()
    private let caption = SectionCaption("Start with an agent")
    private let problem = EmptyStateLabel("")
    private let start: Choice
    private let lesson: Choice

    var focusStops: [NSView] {
        [start, lesson].filter { !$0.row.isHidden && $0.action.isEnabled }.map(\.action)
    }

    init(start activate: @escaping () -> Void, learn: @escaping () -> Void) {
        start = Choice(activate: activate)
        lesson = Choice(activate: learn)
        stack.orientation = .vertical
        stack.spacing = ChromeMetrics.Spacing.s6
        for item in [caption, start.row, lesson.row, problem] {
            stack.addArrangedSubview(item)
            item.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        let piece = StepPieceView([stack], legend: StepShortcutList())
        super.init(frame: .zero)
        addSubview(piece)
        piece.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            piece.leadingAnchor.constraint(equalTo: leadingAnchor),
            piece.trailingAnchor.constraint(equalTo: trailingAnchor),
            piece.topAnchor.constraint(equalTo: topAnchor), piece.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func render(
        agent: ManagedAgent?, isConnected: Bool, target: OnboardingAgentStart.Target?, enabled: Bool, retry: Bool,
        problem message: String?
    ) {
        let showsStart = agent != nil || retry
        caption.isHidden = !showsStart
        start.row.isHidden = !showsStart
        lesson.row.isHidden = agent == nil || retry
        stack.isHidden = !showsStart && message == nil
        problem.isHidden = message == nil
        problem.stringValue = message ?? ""
        for choice in [start, lesson] { choice.action.isEnabled = enabled }
        if retry {
            return start.render(
                ListRow.Content(title: "Couldn't check for installed agents"), action: "Retry",
                label: "Retry checking for installed agents")
        }
        guard let agent else { return }
        renderStart(agent, in: target)
        renderLesson(agent, isConnected: isConnected)
    }

    private func renderStart(_ agent: ManagedAgent, in target: OnboardingAgentStart.Target?) {
        let title = "Start \(agent.displayName) in \(target?.name ?? "a project")"
        let subtitle = target.map { HomeFolder.abbreviating($0.folder.path) } ?? "Choose the folder to open."
        start.render(
            ListRow.Content(
                title: title, subtitle: subtitle, subtitleTruncation: .byTruncatingMiddle,
                subtitleFace: target == nil ? .text : .mono, leading: .process(ProcessIcon.forProgram(agent.rawValue))),
            action: target == nil ? "Choose…" : "Start",
            label: target == nil ? "Choose a folder for \(agent.displayName)" : title)
    }

    private func renderLesson(_ agent: ManagedAgent, isConnected: Bool) {
        let title = "Learn ZenTerm with \(agent.displayName)"
        lesson.render(
            ListRow.Content(
                title: title,
                subtitle: isConnected
                    ? "It shows you around in a new workspace." : "Connect it to take the lesson.",
                leading: .process(ProcessIcon.forProgram(agent.rawValue))),
            action: isConnected ? "Start" : "Connect…",
            label: isConnected ? title : "Connect \(agent.displayName) to take the lesson")
    }
}
