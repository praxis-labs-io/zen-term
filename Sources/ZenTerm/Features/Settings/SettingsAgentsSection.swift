import AgentSetup
import AppKit

final class SettingsAgentsSection: SettingsFormSection {
    override var landing: SettingsLanding { .agents }
    override var rows: [SettingsRowDescription] { Self.rowDescriptions }
    static let rowDescriptions: [SettingsRowDescription] =
        ManagedAgent.allCases.flatMap { agent -> [SettingsRowDescription] in
            let caption = "Teach \(agent.displayName) to use zen" + (agent == .agy ? " (beta)" : "")
            return [
                SettingsRowDescription(
                    name: caption, description: AgentCodeSetup.summary(for: agent, state: .notInstalled),
                    group: agent.displayName, focusKey: setupKey(for: agent)),
                SettingsRowDescription(
                    name: "Update zen for \(agent.displayName)", group: agent.displayName,
                    focusKey: updateKey(for: agent),
                    availability: .conditional),
            ]
        } + [
            .init(
                name: "Agent programs", description: "Added to the built-in agents", group: "Programs",
                settingKey: "agents",
                focusKey: "agents"),
            .init(
                name: "List agent processes", description: "Dev servers and test runs, under their agent",
                group: "Programs",
                settingKey: "agent-processes", focusKey: "agent-processes"),
            .init(
                name: "Notify me when an agent needs attention", description: "System banner when the app is unfocused",
                group: "Attention", settingKey: "agent-notifications", focusKey: "agent-notifications"),
        ]
    override var footerHint: String? { "Set Up and Remove apply right away" }

    private var setupStates: [ManagedAgent: AgentSetupState] = [:]
    private var refreshGenerations: [ManagedAgent: UInt64] = [:]
    private var busyAgents: Set<ManagedAgent> = []

    override func populate() {
        busyAgents = []
        for agent in ManagedAgent.allCases {
            addGroup(agent.displayName, resettable: false) { self.addAgentSetupRows(for: agent) }
        }
        addGroup("Programs") {
            self.addTextRow(
                key: "agents", caption: "Agent programs", blurb: "Added to the built-in agents",
                placeholder: "opencode, aider", read: { $0.agents.joined(separator: ", ") })
            self.addToggleRow(
                key: "agent-processes", caption: "List agent processes",
                blurb: "Dev servers and test runs, under their agent", read: { $0.agentProcesses })
        }
        addGroup("Attention") {
            self.addToggleRow(
                key: "agent-notifications", caption: "Notify me when an agent needs attention",
                blurb: "System banner when the app is unfocused", read: { $0.agentNotifications })
        }
    }

    static func setupKey(for agent: ManagedAgent) -> String { "\(agent.rawValue)-setup" }
    static func updateKey(for agent: ManagedAgent) -> String { "\(agent.rawValue)-update" }

    private func addAgentSetupRows(for agent: ManagedAgent) {
        let setup = AppButton(title: "Set Up", variant: .muted)
        let update = AppButton(title: "Update", variant: .primary)
        setup.isKeyboardFocusable = true
        update.isKeyboardFocusable = true
        let caption = "Teach \(agent.displayName) to use zen" + (agent == .agy ? " (beta)" : "")
        addCustomRow(
            key: Self.setupKey(for: agent), caption: caption,
            description: AgentCodeSetup.summary(for: agent, state: .notInstalled), control: setup, focusStop: setup,
            width: nil, refresh: {}, leading: IconBadge(process: ProcessIcon.forAgent(agent.displayName), size: .small))
        let updateLeading = NSView()
        updateLeading.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            updateLeading.widthAnchor.constraint(equalToConstant: IconBadge.Size.small.side),
            updateLeading.heightAnchor.constraint(equalToConstant: IconBadge.Size.small.side),
        ])
        addCustomRow(
            key: Self.updateKey(for: agent), caption: "Update zen for \(agent.displayName)",
            description: "", control: update, focusStop: update, width: nil, refresh: {}, leading: updateLeading)
        rowFor(Self.updateKey(for: agent))?.isHidden = true
        update.isHidden = true

        setup.onTap = { [weak self, weak setup, weak update] in
            guard let self, let setup, let update, setup.isEnabled, !busyAgents.contains(agent) else { return }
            let state = setupStates[agent] ?? .notInstalled
            refreshSetup(
                for: agent, applying: state == .notInstalled ? .install : .remove, setup: setup, update: update)
        }
        update.onTap = { [weak self, weak setup, weak update] in
            guard let self, let setup, let update, update.isEnabled, !busyAgents.contains(agent) else { return }
            refreshSetup(for: agent, applying: .install, setup: setup, update: update)
        }
        refreshSetup(for: agent, applying: nil, setup: setup, update: update)
    }

    private func refreshSetup(
        for agent: ManagedAgent, applying change: AgentCodeSetup.Change?, setup: AppButton,
        update: AppButton
    ) {
        let generation = (refreshGenerations[agent] ?? 0) &+ 1
        refreshGenerations[agent] = generation
        let setupWasFocused = KeyboardFocus.isFocused(setup, in: setup.window)
        let updateWasFocused = KeyboardFocus.isFocused(update, in: update.window)
        let updateWasVisible = !update.isHidden
        let isApplying = change != nil
        if isApplying {
            busyAgents.insert(agent)
            setFocusStopAvailable(setup, false)
            setFocusStopAvailable(update, false)
            setup.isEnabled = !updateWasFocused
            update.isEnabled = !setupWasFocused
        } else {
            setup.isEnabled = false
            update.isEnabled = false
        }
        let row = rowFor(Self.setupKey(for: agent))
        let updateRow = rowFor(Self.updateKey(for: agent))
        AgentCodeSetup.refresh(agent, applying: change) {
            [weak self, weak setup, weak update, weak row, weak updateRow] result in
            guard let self, let setup, let update, let row,
                row === rowFor(Self.setupKey(for: agent)), refreshGenerations[agent] == generation
            else { return }
            busyAgents.remove(agent)
            setFocusStopAvailable(setup, true)
            setFocusStopAvailable(update, true)
            let state: AgentSetupState
            let succeeded: Bool
            switch result {
            case .success(let refreshedState):
                setupStates[agent] = refreshedState
                state = refreshedState
                succeeded = true
                row.showMessage(nil)
            case .failure(let error):
                state = setupStates[agent] ?? .notInstalled
                succeeded = false
                row.showMessage(error.message)
            }
            row.setDescription(AgentCodeSetup.summary(for: agent, state: state))
            setup.setTitle(state == .notInstalled ? "Set Up" : "Remove")
            setup.isEnabled = true
            let description = updateDescription(for: agent, state: state)
            let shouldShowUpdate = succeeded ? description != nil : updateWasVisible
            let focusedAction = setupWasFocused ? setup : (updateWasFocused ? update : nil)
            let shouldRestoreFocus = focusedAction.map { setup.window?.firstResponder === $0 } ?? false
            let focusTarget = focusedAction === update && shouldShowUpdate ? update : setup
            if shouldRestoreFocus { setup.window?.makeFirstResponder(focusTarget) }
            updateRow?.setDescription(shouldShowUpdate ? (description ?? "") : "")
            updateRow?.isHidden = !shouldShowUpdate
            update.isHidden = !shouldShowUpdate
            update.isEnabled = shouldShowUpdate && (agent.permitsReplacingEdits || description != nil)
            if shouldRestoreFocus {
                let revealTarget = shouldShowUpdate && focusTarget === update ? update : setup
                KeyboardFocus.reveal(revealTarget, among: detailStops())
            }
        }
    }

    private func updateDescription(for agent: ManagedAgent, state: AgentSetupState) -> String? {
        switch state {
        case .outdated: "An older version is installed"
        case .edited:
            switch agent {
            case .claude: "Updating replaces your edits"
            case .pi: "Updating replaces the extension"
            case .agy: "Move any edited files aside, then update"
            }
        case .notInstalled, .newer, .conflict, .current: nil
        }
    }
}
