import AgentSetup
import AppKit

final class SettingsGeneralSection: SettingsFormSection {
    override var navTitle: String { "General" }

    static let claudeSetupKey = "claude-setup"
    static let claudeUpdateKey = "claude-update"
    static let piSetupKey = "pi-setup"
    static let piUpdateKey = "pi-update"
    private weak var claudeSetupButton: AppButton?
    private weak var claudeUpdateButton: AppButton?
    private weak var piSetupButton: AppButton?
    private weak var piUpdateButton: AppButton?
    private var claudeSetupState: ClaudeSetup.State = .notInstalled
    private var piSetupState: PiSetup.State = .notInstalled

    override func populate() {
        addGroup("Agents") {
            self.addToggleRow(
                key: "agent-notifications", caption: "Notify me when an agent needs attention",
                blurb: "System banner when the app is unfocused", read: { $0.agentNotifications })
            self.addTextRow(
                key: "agents", caption: "Agent programs",
                blurb: "claude, codex and pi are built in", placeholder: "gemini, opencode",
                read: { $0.agents.joined(separator: ", ") })
            self.addToggleRow(
                key: "agent-processes", caption: "List the programs agents start",
                blurb: "Dev servers and test runs, under their agent", read: { $0.agentProcesses })
            self.addClaudeSetupRow()
            self.addPiSetupRow()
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

    private func addClaudeSetupRow() {
        let button = AppButton(title: "Set Up", variant: .muted)
        button.isKeyboardFocusable = true
        button.isEnabled = false
        button.onTap = { [weak self] in
            guard let self else { return }
            applyClaudeSetup(claudeSetupState == .notInstalled ? .install : .remove)
        }
        claudeSetupButton = button
        addCustomRow(
            key: Self.claudeSetupKey, caption: "Teach Claude Code to use zen",
            description: "The zen skill and a session hook, in \(ClaudeCodeSetup.folderName)", control: button,
            focusStop: button,
            width: nil, refresh: {})
        addClaudeUpdateRow()
        ClaudeCodeSetup.refresh { [weak self] in self?.showClaudeSetup($0) }
    }

    private func addClaudeUpdateRow() {
        let update = AppButton(title: "Update", variant: .muted)
        update.isKeyboardFocusable = true
        update.onTap = { [weak self] in self?.applyClaudeSetup(.install) }
        claudeUpdateButton = update
        addCustomRow(
            key: Self.claudeUpdateKey, caption: "Update zen for Claude Code", description: "", control: update,
            focusStop: update, width: nil,
            refresh: { [weak self] in self?.showClaudeUpdate() })
        showClaudeUpdate()
    }

    private func showClaudeUpdate() {
        let description = Self.claudeUpdateDescription(for: claudeSetupState)
        let row = rowFor(Self.claudeUpdateKey)
        row?.setDescription(description ?? "")
        row?.isHidden = description == nil
        claudeUpdateButton?.isHidden = description == nil
    }

    private func applyClaudeSetup(_ change: ClaudeCodeSetup.Change) {
        claudeSetupButton?.isEnabled = false
        claudeUpdateButton?.isEnabled = false
        ClaudeCodeSetup.refresh(applying: change) { [weak self] in self?.showClaudeSetup($0) }
    }

    private func showClaudeSetup(_ result: Result<ClaudeSetup.State, ClaudeSetupError>) {
        let row = rowFor(Self.claudeSetupKey)
        switch result {
        case .success(let state):
            claudeSetupState = state
            row?.showMessage(nil)
        case .failure(let error):
            row?.showMessage(error.message)
        }
        claudeSetupButton?.setTitle(claudeSetupState == .notInstalled ? "Set Up" : "Remove")
        claudeSetupButton?.isEnabled = true
        claudeUpdateButton?.isEnabled = true
        showClaudeUpdate()
    }

    private static func claudeUpdateDescription(for state: ClaudeSetup.State) -> String? {
        switch state {
        case .outdated: "An older version is installed."
        case .edited: "Your zen setup has changes, and updating replaces them."
        case .notInstalled, .newer, .current: nil
        }
    }

    private func addPiSetupRow() {
        let button = AppButton(title: "Set Up", variant: .muted)
        button.isKeyboardFocusable = true
        button.isEnabled = false
        button.onTap = { [weak self] in
            guard let self else { return }
            applyPiSetup(piSetupState == .notInstalled ? .install : .remove)
        }
        piSetupButton = button
        addCustomRow(
            key: Self.piSetupKey, caption: "Teach Pi to use zen (beta)",
            description: "The zen skill and an extension, in \(PiCodeSetup.folderName)", control: button,
            focusStop: button,
            width: nil, refresh: {})
        addPiUpdateRow()
        PiCodeSetup.refresh { [weak self] in self?.showPiSetup($0) }
    }

    private func addPiUpdateRow() {
        let update = AppButton(title: "Update", variant: .muted)
        update.isKeyboardFocusable = true
        update.onTap = { [weak self] in self?.applyPiSetup(.install) }
        piUpdateButton = update
        addCustomRow(
            key: Self.piUpdateKey, caption: "Update zen for Pi", description: "", control: update,
            focusStop: update, width: nil,
            refresh: { [weak self] in self?.showPiUpdate() })
        showPiUpdate()
    }

    private func showPiUpdate() {
        let description = Self.piUpdateDescription(for: piSetupState)
        let row = rowFor(Self.piUpdateKey)
        row?.setDescription(description ?? "")
        row?.isHidden = description == nil
        piUpdateButton?.isHidden = description == nil
    }

    private func applyPiSetup(_ change: PiCodeSetup.Change) {
        piSetupButton?.isEnabled = false
        piUpdateButton?.isEnabled = false
        PiCodeSetup.refresh(applying: change) { [weak self] in self?.showPiSetup($0) }
    }

    private func showPiSetup(_ result: Result<PiSetup.State, PiSetupError>) {
        let row = rowFor(Self.piSetupKey)
        switch result {
        case .success(let state):
            piSetupState = state
            row?.showMessage(nil)
        case .failure(let error):
            row?.showMessage(error.message)
        }
        piSetupButton?.setTitle(piSetupState == .notInstalled ? "Set Up" : "Remove")
        piSetupButton?.isEnabled = true
        piUpdateButton?.isEnabled = true
        showPiUpdate()
    }

    private static func piUpdateDescription(for state: PiSetup.State) -> String? {
        switch state {
        case .outdated: "An older version is installed."
        case .edited: "Your zen setup has changes, and updating replaces them."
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
