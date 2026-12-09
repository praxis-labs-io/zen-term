import AppKit
import TerminalKit

final class MachineFormOverlay: ModalShell, ModalOverlay {
    struct Actions {
        let change: (_ change: MachineChange, _ machine: String) async throws -> Void
        let reconnect: (_ machine: String) -> Void
        let bundledBuild: () async -> String?
        let setup: (MachineSetup.Job) -> MachineSetup
    }

    enum Outcome {
        case renamed(String)
        case removed
    }

    private var machine: TerminalKit.Machine
    private let actions: Actions
    private let lookUp: (String) -> TerminalKit.Machine?
    private let onDone: (Outcome) -> Void
    private var bundledBuild: String?
    private var running: Task<Void, Never>?
    private var observer: NSObjectProtocol?

    private let header = ModalHeader(title: "Edit Machine", chip: .host)
    private let targetField = FieldBox(placeholder: "")
    private lazy var targetGroup = LabeledField(caption: SectionCaption("Target"), control: targetField)
    private let nameField = FieldBox(placeholder: "Its name on this Mac")
    private lazy var nameGroup = LabeledField(caption: SectionCaption("Name"), control: nameField)
    private let messageLabel = FormErrorLabel()
    private let logInButton = AppButton(title: "Log In", variant: .secondary)
    private let reconnectButton = AppButton(title: "Reconnect", variant: .secondary)
    private let updateButton = AppButton(title: "Update", variant: .secondary)
    private let removeButton = AppButton(title: "Remove", variant: .destructive)
    private let cancelButton = AppButton(title: "Cancel", variant: .secondary)
    private let saveButton = ModalShell.submitButton(title: "Save")

    init(
        machine: TerminalKit.Machine, actions: Actions, lookUp: @escaping (String) -> TerminalKit.Machine?,
        onDone: @escaping (Outcome) -> Void, onCancel: @escaping () -> Void, onDismiss: @escaping () -> Void
    ) {
        self.machine = machine
        self.actions = actions
        self.lookUp = lookUp
        self.onDone = onDone
        super.init(width: ChromeMetrics.Modal.compact, onCancel: onCancel, onDismiss: onDismiss)
        embed(buildContent())
        observeMachine()
        Task { [weak self, actions] in
            let build = await actions.bundledBuild()
            self?.bundledBuild = build
            self?.showMachine()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    isolated deinit {
        observer.map(NotificationCenter.default.removeObserver)
        running?.cancel()
    }

    func owns(_ chord: Chord) -> Bool { chord == Self.submitChord }

    override var hasUnsavedChanges: Bool { enteredName != machine.name }

    func focusInitialResponder() {
        if let card = confirm.card { return card.focusInitialResponder() }
        window?.makeFirstResponder(nameField.field)
    }

    override func reapplyTheme() {
        super.reapplyTheme()
        showTarget()
    }

    // No token, so a login that asks ssh's question fails at once with zen's reason instead of waiting on nobody.
    private static var unansweredAskpass: LoginAskpass? {
        MachineLogins.askpassProgram().map { LoginAskpass(program: $0, environment: [:]) }
    }

    func start(_ action: MachineAction) {
        switch action {
        case .logIn: run(.logIn(askpass: Self.unansweredAskpass))
        case .update: run(.update)
        }
    }

    static func offersUpdate(_ machine: TerminalKit.Machine, bundledBuild: String?) -> Bool {
        if machine.state == .needsUpdate { return true }
        guard let bundledBuild, let build = machine.build else { return false }
        return build != bundledBuild
    }

    static func removePrompt(named name: String) -> ConfirmPrompt {
        ConfirmPrompt(
            title: "Remove \(name)",
            body: .message("\(name)'s workspaces leave this Mac's sidebar. Its programs keep running there."),
            confirmLabel: "Remove")
    }

    private var enteredName: String { nameField.text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var stops: [NSView] {
        [nameField.field, logInButton, reconnectButton]
            + (updateButton.isHidden ? [] : [updateButton]) + [removeButton, cancelButton, saveButton]
    }

    private func buildContent() -> NSStackView {
        targetField.field.isEditable = false
        targetField.field.isSelectable = false
        nameField.setText(machine.name)
        nameField.onSubmit = { [weak self] in self?.save() }
        nameField.onEnter = { [weak self] in self?.save() }
        nameField.onChange = { [weak self] in
            self?.nameGroup.setMessage(nil)
            self?.messageLabel.clear()
        }

        logInButton.onTap = { [weak self] in self?.run(.logIn(askpass: Self.unansweredAskpass)) }
        reconnectButton.onTap = { [weak self] in self?.reconnect() }
        updateButton.onTap = { [weak self] in self?.run(.update) }
        removeButton.onTap = { [weak self] in self?.remove() }
        cancelButton.onTap = { [weak self] in self?.cancelDiscardingChanges() }
        saveButton.onTap = { [weak self] in self?.save() }
        for button in [logInButton, reconnectButton, updateButton, removeButton, cancelButton, saveButton] {
            button.isKeyboardFocusable = true
            button.onTab = { [weak self, weak button] in self?.step(from: button, by: 1) }
            button.onBacktab = { [weak self, weak button] in self?.step(from: button, by: -1) }
            button.onArrowRight = { [weak self, weak button] in self?.step(from: button, by: 1) }
            button.onArrowLeft = { [weak self, weak button] in self?.step(from: button, by: -1) }
        }
        nameField.onTab = { [weak self] in self?.step(from: self?.nameField.field, by: 1) }
        nameField.onBacktab = { [weak self] in self?.step(from: self?.nameField.field, by: -1) }
        nameField.onArrowDown = { [weak self] in self?.focus(self?.logInButton) }
        for button in [logInButton, reconnectButton, updateButton] {
            button.onArrowUp = { [weak self] in self?.focus(self?.nameField.field) }
        }

        let machineActions = NSStackView(views: [logInButton, reconnectButton, updateButton])
        machineActions.orientation = .horizontal
        machineActions.spacing = ChromeMetrics.Spacing.s8
        let footer = ModalActionBar(leading: [removeButton], trailing: [cancelButton, saveButton])

        let content = NSStackView(
            views: [header, targetGroup, nameGroup, machineActions, messageLabel, footer])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = ChromeMetrics.Spacing.modalSectionGap
        content.edgeInsets = ChromeMetrics.Spacing.modalInsets
        content.translatesAutoresizingMaskIntoConstraints = false
        for view in content.arrangedSubviews where view !== machineActions {
            view.widthAnchor.constraint(
                equalTo: content.widthAnchor,
                constant: -(ChromeMetrics.Spacing.modalInsets.left + ChromeMetrics.Spacing.modalInsets.right)
            ).isActive = true
        }
        showMachine()
        return content
    }

    private func step(from view: NSView?, by delta: Int) {
        let stops = stops
        guard let view, let index = stops.firstIndex(where: { $0 === view }) else { return }
        focus(stops[(index + delta + stops.count) % stops.count])
    }

    private func observeMachine() {
        observer = NotificationCenter.default.addObserver(
            forName: .machinesDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let machine = self.lookUp(self.machine.id) else { return }
                if machine.name != self.machine.name, self.enteredName == self.machine.name {
                    self.nameField.setText(machine.name)
                }
                self.machine = machine
                self.showMachine()
            }
        }
    }

    private func showMachine() {
        showTarget()
        let hidesUpdate = !Self.offersUpdate(machine, bundledBuild: bundledBuild)
        if hidesUpdate, KeyboardFocus.isFocused(updateButton, in: window) { focus(logInButton) }
        updateButton.isHidden = hidesUpdate
    }

    private func showTarget() {
        let chrome = Theme.current.chrome
        let line = NSMutableParagraphStyle()
        line.lineBreakMode = .byTruncatingTail
        let font = targetField.field.font ?? ChromeType.font(.body)
        let text = NSMutableAttributedString(
            string: machine.target,
            attributes: [.font: font, .foregroundColor: chrome.ink(.normal), .paragraphStyle: line])
        text.append(
            NSAttributedString(
                string: "  \(machine.state.word)",
                attributes: [.font: font, .foregroundColor: chrome.ink(.muted), .paragraphStyle: line]))
        targetField.field.maximumNumberOfLines = 1
        targetField.field.attributedStringValue = text
    }

    private func reconnect() {
        guard running == nil, !isDismissing else { return }
        messageLabel.clear()
        actions.reconnect(machine.name)
    }

    private func save() {
        guard running == nil, !isDismissing, !confirm.isShowing else { return }
        let name = enteredName
        guard !name.isEmpty else {
            nameGroup.setMessage("Enter a name.")
            return focus(nameField.field)
        }
        guard name != machine.name else { return cancel() }
        run(.rename(to: name)) { [weak self] in self?.onDone(.renamed(name)) }
    }

    private func remove() {
        guard running == nil, !isDismissing, confirm.card == nil else { return }
        messageLabel.clear()
        confirm.present(
            ConfirmCard(
                Self.removePrompt(named: machine.name),
                onCancel: { [weak self] in self?.confirm.dismiss { self?.focus(self?.removeButton) } },
                onConfirm: { [weak self] in
                    self?.confirm.dismiss { self?.run(.remove) { self?.onDone(.removed) } }
                }))
    }

    private func run(_ change: MachineChange, then done: (() -> Void)? = nil) {
        guard running == nil, !isDismissing else { return }
        let name = machine.name
        let button = button(for: change)
        messageLabel.show(Self.progress(of: change, name: name), tone: .muted)
        setRunning(true)
        running = Task { [weak self, actions] in
            let failure: String?
            do {
                try await actions.change(change, name)
                failure = nil
            } catch {
                failure = error.localizedDescription
            }
            guard let self, !Task.isCancelled else { return }
            self.running = nil
            self.setRunning(false)
            if let failure {
                self.messageLabel.show(Self.failed(change, name: name, because: failure))
                return self.focus(button)
            }
            self.messageLabel.clear()
            done?()
        }
    }

    private func button(for change: MachineChange) -> AppButton {
        switch change {
        case .rename: saveButton
        case .logIn: logInButton
        case .update: updateButton
        case .remove: removeButton
        }
    }

    private func setRunning(_ isRunning: Bool) {
        for button in [logInButton, reconnectButton, updateButton, removeButton, saveButton] {
            button.isEnabled = !isRunning
        }
    }

    static func progress(of change: MachineChange, name: String) -> String {
        switch change {
        case .rename: "Renaming \(name)…"
        case .logIn: "Logging in to \(name)…"
        case .update: "Updating \(name). Its programs keep running."
        case .remove: "Removing \(name)…"
        }
    }

    static func failed(_ change: MachineChange, name: String, because reason: String) -> String {
        switch change {
        case .rename: "Couldn't rename \(name): \(reason)"
        case .logIn: "Couldn't log in to \(name): \(reason)"
        case .update: "Couldn't update \(name): \(reason)"
        case .remove: "Couldn't remove \(name): \(reason)"
        }
    }
}
