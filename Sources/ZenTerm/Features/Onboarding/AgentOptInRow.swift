import AgentSetup
import AppKit

// One agent's setup. The whole row turns it on, and an agent already set up says so in place of the switch.
final class AgentOptInRow: SettingsFocusRow {
    private let agent: ManagedAgent
    private let optIn: AgentOptIn
    private let toggle: ToggleSwitch
    private let spinner = Spinner()

    init(agent: ManagedAgent, optIn: AgentOptIn) {
        self.agent = agent
        self.optIn = optIn
        toggle = ToggleSwitch { [weak optIn] in optIn?.select(agent, $0) }
        super.init(Self.content(for: agent, optIn))
        toggle.setAccessibilityElement(false)
        setAccessibilityRole(.checkBox)
        setAccessibilitySubrole(.switch)
        setAccessibilityLabel("Connect \(title)")
        spinner.isSpinning = true
        onChoose = { [weak self] in self?.flip() }
        heightAnchor.constraint(equalToConstant: ChromeMetrics.StepCards.row).isActive = true
        update()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var canChoose: Bool { optIn.canSelect(agent) && !optIn.isApplying }

    override var acceptsFirstResponder: Bool { canChoose && super.acceptsFirstResponder }

    private func flip() {
        if canChoose { optIn.select(agent, !optIn.isSelected(agent)) }
    }

    func update() {
        let isConnecting = optIn.isConnecting(agent)
        toggle.setOn(optIn.isSelected(agent))
        toggle.isEnabled = !optIn.isApplying
        render(
            Self.content(for: agent, optIn),
            accessories: isConnecting ? [spinner] : optIn.canSelect(agent) ? [toggle] : [])
        setAccessibilityLabel("Connect \(title)")
        setAccessibilityEnabled(canChoose)
        setAccessibilityValue(optIn.isSelected(agent) || optIn.status(of: agent) == .existing(.current))
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        if canChoose { super.resetCursorRects() }
    }

    static func content(for agent: ManagedAgent, _ optIn: AgentOptIn) -> Content {
        var content = Content(
            title: agent.displayName + (agent == .agy ? " (beta)" : ""), subtitle: adds(agent),
            leading: .process(ProcessIcon.forAgent(agent.displayName)))
        switch optIn.status(of: agent) {
        case .checking, .available: break
        case .failed(let error):
            guard !optIn.isConnecting(agent) else { break }
            content.subtitle = error
            content.subtitleIsWarning = true
        case .unreadable(let error):
            content.subtitle = error
            content.subtitleIsWarning = true
        case .existing(let found):
            content.note = found == .edited ? "Edited" : "Connected"
            content.subtitle = detail(for: agent, found)
            content.subtitleIsWarning = optIn.metConflict(agent)
        }
        return content
    }

    // Counts no files, since a later version may add another.
    private static func adds(_ agent: ManagedAgent) -> String {
        switch agent {
        case .claude: "Adds skills and hooks"
        case .pi: "Adds an extension"
        case .agy: "Adds a plugin"
        }
    }

    private static func detail(for agent: ManagedAgent, _ found: AgentSetupState) -> String {
        switch found {
        case .outdated: "An older version is installed. Update it in Settings."
        case .edited: "This setup has changes. Review it in Settings."
        case .newer: "Installed by a newer ZenTerm"
        case .notInstalled, .conflict, .current: AgentCodeSetup.summary(for: agent, state: found)
        }
    }
}
