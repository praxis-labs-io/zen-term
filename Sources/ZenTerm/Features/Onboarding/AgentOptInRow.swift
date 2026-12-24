import AgentSetup
import AppKit

final class AgentOptInRow: NSView, ThemeReapplying {
    private typealias Space = ChromeMetrics.Spacing
    private let agent: ManagedAgent
    private let optIn: AgentOptIn
    private let row: LayoutRow
    private let spinner = Spinner()
    private let state = NSTextField(labelWithString: "")
    let toggle: ToggleSwitch
    let resting = NSLayoutGuide()

    init(agent: ManagedAgent, optIn: AgentOptIn, separated: Bool) {
        self.agent = agent
        self.optIn = optIn
        toggle = ToggleSwitch { [weak optIn] in optIn?.select(agent, $0) }
        let caption = agent.displayName + (agent == .agy ? " (beta)" : "")
        toggle.setAccessibilityLabel("Connect \(caption)")
        state.font = ChromeType.font(.small)
        let control = NSStackView(views: [spinner, state, toggle])
        control.spacing = Space.s8
        row = LayoutRow(caption: caption, description: "", control: control, controlWidth: nil)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let badge = IconBadge(process: ProcessIcon.forAgent(agent.displayName), size: .regular)
        addSubview(badge)
        addSubview(row)
        addLayoutGuide(resting)
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: leadingAnchor),
            badge.topAnchor.constraint(equalTo: topAnchor, constant: Space.s12),
            row.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: Space.s12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor, constant: Space.s10),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Space.s10),
            resting.topAnchor.constraint(equalTo: topAnchor),
            resting.bottomAnchor.constraint(equalTo: row.withoutMessage.bottomAnchor, constant: Space.s10),
        ])
        if separated {
            let divider = Divider()
            addSubview(divider)
            NSLayoutConstraint.activate([
                divider.topAnchor.constraint(equalTo: topAnchor),
                divider.leadingAnchor.constraint(equalTo: leadingAnchor),
                divider.trailingAnchor.constraint(equalTo: trailingAnchor),
            ])
        }
        reapplyTheme()
        update()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update() {
        let status = optIn.status(of: agent)
        let isConnecting = optIn.isConnecting(agent)
        var detail = AgentCodeSetup.summary(for: agent, state: .notInstalled)
        var message: String?
        var word = ""
        var isSelectable = false
        switch status {
        case .checking: break
        case .available: isSelectable = true
        case .failed(let error):
            isSelectable = true
            message = error
        case .unreadable(let error): message = error
        case .existing(let found):
            word = found == .edited ? "Edited" : "Connected"
            if optIn.metConflict(agent) {
                message = Self.detail(for: agent, found)
            } else {
                detail = Self.detail(for: agent, found)
            }
        }
        row.setDescription(detail)
        row.showMessage(isConnecting ? nil : message, kind: optIn.metConflict(agent) ? .diagnostic : .failure)
        state.stringValue = word
        state.isHidden = word.isEmpty
        spinner.isHidden = !isConnecting
        spinner.isSpinning = isConnecting
        toggle.isHidden = !isSelectable || isConnecting
        toggle.isEnabled = !optIn.isApplying
        toggle.setOn(optIn.isSelected(agent))
    }

    private static func detail(for agent: ManagedAgent, _ found: AgentSetupState) -> String {
        switch found {
        case .outdated: "An older version is installed. Update it in Settings."
        case .edited: "This setup has changes. Review it in Settings."
        case .newer: "Installed by a newer ZenTerm"
        case .notInstalled, .conflict, .current: AgentCodeSetup.summary(for: agent, state: found)
        }
    }

    func reapplyTheme() { state.textColor = Theme.current.chrome.ink(.muted) }
}
