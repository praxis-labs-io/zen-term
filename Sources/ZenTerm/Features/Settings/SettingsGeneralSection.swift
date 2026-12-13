import AgentSetup
import AppKit

final class SettingsGeneralSection: SettingsFormSection {
    override var navTitle: String { "General" }

    private var setupStates: [ManagedAgent: AgentSetupState] = [:]

    override func populate() {
        addGroup("Agents") {
            self.addToggleRow(
                key: "agent-notifications", caption: "Notify me when an agent needs attention",
                blurb: "System banner when the app is unfocused", read: { $0.agentNotifications })
            self.addTextRow(
                key: "agents", caption: "Agent programs",
                blurb: "claude, codex, pi, agy, antigravity and gemini are built in",
                placeholder: "opencode, aider",
                read: { $0.agents.joined(separator: ", ") })
            self.addToggleRow(
                key: "agent-processes", caption: "List agent processes",
                blurb: "Dev servers and test runs, under their agent", read: { $0.agentProcesses })
            for agent in ManagedAgent.allCases { self.addAgentSetupRows(for: agent) }
        }
        addGroup("Notifications") {
            self.addSegmentedRow(
                key: "attention-toast", caption: "Notice for a tab that needs you",
                blurb: nil,
                options: Self.dismissalTitles,
                read: { Self.dismissalIndex($0.attentionToast) },
                token: { LayoutFormat.toastDismissalToken(Self.dismissals[$0]) })
            self.addSegmentedRow(
                key: "completion-toast", caption: "Notice for something that finished",
                blurb: nil,
                options: Self.dismissalTitles,
                read: { Self.dismissalIndex($0.completionToast) },
                token: { LayoutFormat.toastDismissalToken(Self.dismissals[$0]) })
            self.addNumericRow(
                key: "toast-duration", caption: "How long a notice that clears itself stays up",
                blurb: "Seconds", range: 1...60,
                read: { CGFloat($0.toastDuration) })
        }
        addGroup("Keep Awake") {
            self.addToggleRow(
                key: "keep-awake-display", caption: "Keep the display on too",
                blurb: "Agents do not need the screen", read: { $0.keepAwakeDisplay })
            self.addSegmentedRow(
                key: "keep-awake-battery-stop", caption: "Stop below battery level",
                blurb: "Ends the hold on battery only",
                options: Self.batteryStopTitles,
                read: { Self.batteryStopIndex($0.keepAwakeBatteryStop) },
                token: { LayoutFormat.batteryStopToken(GeneralConfig.keepAwakeBatteryStops[$0]) })
            self.addNumericRow(
                key: "keep-awake-grace", caption: "Wait after agents finish",
                blurb: "Seconds", range: 0...600,
                read: { CGFloat($0.keepAwakeGrace) }, integer: true)
        }
        addGroup("Menu Bar") {
            self.addToggleRow(
                key: "menu-bar-with-windows", caption: "Show ZenTerm in the menu bar while a window is open",
                blurb: "With no window open, it shows there either way", read: { $0.menuBarWithWindows })
        }
        addGroup("Updates") {
            self.addToggleRow(
                key: "automatic-update-checks", caption: "Check for updates in the background",
                blurb: nil, read: { $0.automaticUpdateChecks })
        }
    }

    static func setupKey(for agent: ManagedAgent) -> String { "\(agent.rawValue)-setup" }

    static func updateKey(for agent: ManagedAgent) -> String { "\(agent.rawValue)-update" }

    private func addAgentSetupRows(for agent: ManagedAgent) {
        let setup = AppButton(title: "Set Up", variant: .muted)
        let update = AppButton(title: "Update", variant: .muted)
        setup.isKeyboardFocusable = true
        update.isKeyboardFocusable = true
        let caption = "Teach \(agent.displayName) to use zen" + (agent == .pi ? " (beta)" : "")
        addCustomRow(
            key: Self.setupKey(for: agent), caption: caption,
            description: setupDescription(for: agent, state: .notInstalled), control: setup, focusStop: setup,
            width: nil, refresh: {})
        addCustomRow(
            key: Self.updateKey(for: agent), caption: "Update zen for \(agent.displayName)",
            description: "", control: update, focusStop: update, width: nil, refresh: {})
        rowFor(Self.updateKey(for: agent))?.isHidden = true
        update.isHidden = true

        setup.onTap = { [weak self, weak setup, weak update] in
            guard let self, let setup, let update else { return }
            let state = setupStates[agent] ?? .notInstalled
            refreshSetup(
                for: agent, applying: state == .notInstalled ? .install : .remove, setup: setup, update: update)
        }
        update.onTap = { [weak self, weak setup, weak update] in
            guard let self, let setup, let update else { return }
            refreshSetup(for: agent, applying: .install, setup: setup, update: update)
        }
        refreshSetup(for: agent, applying: nil, setup: setup, update: update)
    }

    private func refreshSetup(
        for agent: ManagedAgent, applying change: AgentCodeSetup.Change?, setup: AppButton, update: AppButton
    ) {
        setup.isEnabled = false
        update.isEnabled = false
        let row = rowFor(Self.setupKey(for: agent))
        let updateRow = rowFor(Self.updateKey(for: agent))
        AgentCodeSetup.refresh(agent, applying: change) {
            [weak self, weak setup, weak update, weak row, weak updateRow] result in
            guard let self, let setup, let update, let row, row === rowFor(Self.setupKey(for: agent)) else { return }
            switch result {
            case .success(let state):
                setupStates[agent] = state
                row.showMessage(nil)
            case .failure(let error):
                row.showMessage(error.message)
            }
            let state = setupStates[agent] ?? .notInstalled
            row.setDescription(setupDescription(for: agent, state: state))
            setup.setTitle(state == .notInstalled ? "Set Up" : "Remove")
            setup.isEnabled = true
            let description = updateDescription(for: agent, state: state)
            updateRow?.setDescription(description ?? "")
            updateRow?.isHidden = description == nil
            update.isHidden = description == nil
            update.isEnabled = agent.permitsReplacingEdits || description != nil
        }
    }

    private func setupDescription(for agent: ManagedAgent, state: AgentSetupState) -> String {
        let folder = AgentCodeSetup.folderName(for: agent)
        if state == .newer, !agent.permitsReplacingEdits {
            return "A newer version of ZenTerm installed this setup in \(folder)."
        }
        switch agent {
        case .claude: return "The zen skill and a session hook, in \(folder)"
        case .pi: return "The zen skill and an extension, in \(folder)"
        case .codex where state != .notInstalled:
            return "Review the session hook in Codex with /hooks. The files are in \(folder)."
        case .codex, .agy:
            return "The zen skill and a session hook in \(folder)"
        }
    }

    private func updateDescription(for agent: ManagedAgent, state: AgentSetupState) -> String? {
        switch state {
        case .outdated: "An older version is installed."
        case .edited:
            agent.permitsReplacingEdits
                ? "Your zen setup has changes, and updating replaces them."
                : "Repair missing files. Move edited files aside before updating."
        case .notInstalled, .newer, .current: nil
        }
    }

    private static let batteryStopTitles = ["Never", "5%", "10%", "20%"]
    private static func batteryStopIndex(_ stop: Int?) -> Int {
        GeneralConfig.keepAwakeBatteryStops.firstIndex(of: stop) ?? 0
    }

    private static let dismissals: [GeneralConfig.ToastDismissal] = [.off, .sticky, .auto]
    private static let dismissalTitles = ["Off", "Sticky", "Auto"]
    private static func dismissalIndex(_ dismissal: GeneralConfig.ToastDismissal) -> Int {
        dismissals.firstIndex(of: dismissal) ?? 0
    }
}
