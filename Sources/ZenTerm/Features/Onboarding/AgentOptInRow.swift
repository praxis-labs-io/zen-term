import AgentSetup
import AppKit

// One agent's setup. The whole row turns it on, and an agent already set up says so in place of the switch.
final class AgentOptInRow: SettingsFocusRow {
    private let agent: ManagedAgent
    private let optIn: AgentOptIn
    private let toggle = ToggleSwitch { _ in }
    private let spinner = Spinner()
    private let message = FormErrorLabel()

    init(agent: ManagedAgent, optIn: AgentOptIn) {
        self.agent = agent
        self.optIn = optIn
        super.init(Content(title: agent.displayName + (agent == .agy ? " (beta)" : "")))
        toggle.setAccessibilityElement(false)
        setAccessibilityRole(.checkBox)
        setAccessibilitySubrole(.switch)
        spinner.isSpinning = true
        onChoose = { [weak self] in self?.flip() }
        heightAnchor.constraint(greaterThanOrEqualToConstant: ChromeMetrics.StepCards.row).isActive = true
        update()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var canChoose: Bool { optIn.canSelect(agent) && !optIn.isApplying }

    override var acceptsFirstResponder: Bool { canChoose && super.acceptsFirstResponder }

    private func flip() {
        if canChoose { optIn.select(agent, !optIn.isSelected(agent)) }
    }

    // The switch only shows the choice. A click on it would take the keyboard, and it keeps every arrow to itself.
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    func update() {
        let isConnecting = optIn.isConnecting(agent)
        let isOn = optIn.isSelected(agent)
        toggle.setOn(isOn, animated: window != nil)
        toggle.isEnabled = !optIn.isApplying
        showWarning()
        render(content(), accessories: isConnecting ? [spinner] : optIn.canSelect(agent) ? [toggle] : [])
        setAccessibilityLabel("Connect \(title)")
        setAccessibilityEnabled(canChoose)
        setAccessibilityValue(isOn || optIn.status(of: agent) == .existing(.current))
        window?.invalidateCursorRects(for: self)
    }

    private func showWarning() {
        setAccessibilityHelp(warning)
        guard let warning else {
            message.clear()
            footnote = nil
            return
        }
        footnote = message
        message.show(warning, tone: .warning)
    }

    override func resetCursorRects() {
        if canChoose { super.resetCursorRects() }
    }

    var warning: String? {
        switch optIn.status(of: agent) {
        case .checking, .available: nil
        case .failed(let error): optIn.isConnecting(agent) ? nil : error
        case .unreadable(let error): error
        case .existing(let found): optIn.metConflict(agent) ? Self.detail(for: agent, found) : nil
        }
    }

    // A warning takes the second line's place, and as many lines as it needs.
    private func content() -> Content {
        var content = Content(title: title, leading: .process(ProcessIcon.forAgent(agent.displayName)))
        if case .existing(let found) = optIn.status(of: agent) {
            content.note = found == .edited ? "Edited" : "Connected"
            content.subtitle = Self.detail(for: agent, found)
        } else {
            content.subtitle = Self.adds(agent)
        }
        if warning != nil { content.subtitle = nil }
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
