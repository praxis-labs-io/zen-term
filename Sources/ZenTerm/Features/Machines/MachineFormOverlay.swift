import AppKit
import TerminalKit

final class MachineFormOverlay: ModalShell, ModalOverlay {
    struct Actions {
        let change: (_ change: MachineChange, _ machine: String) async throws -> Void
        let reconnect: (_ machine: String, _ ended: @escaping @MainActor (_ failure: Error?) -> Void) -> Void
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
    private let logIn: (TerminalKit.Machine) -> Void
    private let onDone: (Outcome) -> Void
    private var bundledBuild: String?
    private var running: Task<Void, Never>?
    private var observer: NSObjectProtocol?
    private var activity = MachineConnection.Activity.resting
    private var lingering: MainClock.Cancel?
    private let clock: MainClock

    private let page: SettingsEditorPage?
    private var login: MachineSetupOverlay?
    var isLoggingIn: Bool { login != nil }

    func stopLogin() { login?.stopIfNeeded() }

    func cancelLogin() { login?.cancel() }
    private lazy var header = ModalHeader(title: "Edit Machine", chip: .host)
    private let nameField = FieldBox(placeholder: "Its name on this Mac")
    private lazy var nameGroup = LabeledField(
        caption: SectionCaption(tileFields == nil ? "Name" : "Server Name"), control: nameField)
    private let tileFields: MachineAppearanceFields?
    private let connection = ConnectionBox()
    private lazy var connectionGroup = LabeledField(caption: SectionCaption("Connection"), control: connection)
    private let removeButton = AppButton(title: "Remove", variant: .destructive)
    private let cancelButton = AppButton(title: "Cancel", variant: .secondary)
    private let saveButton = ModalShell.submitButton(title: "Save")

    init(
        machine: TerminalKit.Machine, actions: Actions, lookUp: @escaping (String) -> TerminalKit.Machine?,
        logIn: @escaping (TerminalKit.Machine) -> Void, onDone: @escaping (Outcome) -> Void,
        onCancel: @escaping () -> Void, onDismiss: @escaping () -> Void, clock: MainClock = TimerClock(),
        page: SettingsEditorPage? = nil
    ) {
        self.page = page
        tileFields =
            page != nil && GeneralConfig.current.machineTiles
            ? MachineAppearanceFields(id: machine.id, name: machine.name) : nil
        self.machine = machine
        self.clock = clock
        self.actions = actions
        self.lookUp = lookUp
        self.logIn = logIn
        self.onDone = onDone
        super.init(width: ChromeMetrics.Modal.compact, onCancel: onCancel, onDismiss: onDismiss)
        configureFields()
        if let page {
            tileFields?.wire(
                move: { [weak self] in self?.step(from: $0, by: $1) },
                save: { [weak self] in self?.save() })
            page.install(fields: (tileFields?.fields ?? []) + [nameGroup, connectionGroup], footer: actionsBar)
            tileFields?.display.onArrowLeft = { [weak page] in page?.exitToNav() }
            nameField.onArrowLeft = { [weak page] in page?.exitToNav() }
            page.back.onArrowLeft = { [weak page] in page?.exitToNav() }
        } else {
            embed(buildContent())
        }
        showMachine()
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

    override func reapplyTheme() {
        super.reapplyTheme()
        login?.reapplyTheme()
    }

    override var isBusy: Bool { page != nil && (running != nil || login?.isBusy == true) }

    override var hasUnsavedChanges: Bool { enteredName != machine.name || tileFields?.isEdited == true }

    func focusInitialResponder() {
        if let card = confirm.card { return card.focusInitialResponder() }
        focus(tileFields?.display.field ?? nameField.field)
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

    var connectionForTesting: ConnectionBox { connection }

    var stops: [NSView] {
        if let login { return login.stops }
        return [page?.back].compactMap { $0 }
            + (tileFields?.stops ?? [])
            + [nameField.field, connection.action, removeButton, cancelButton, saveButton]
    }

    override func focus(_ view: NSView?) {
        guard let view, let target = Self.stop(at: view, in: stops) else { return }
        target.window?.makeFirstResponder(target)
    }

    private func configureFields() {
        nameField.field.setAccessibilityLabel(tileFields == nil ? "Name" : "Server Name")
        nameField.setText(machine.name)
        nameField.onSubmit = { [weak self] in self?.save() }
        nameField.onEnter = { [weak self] in self?.save() }
        nameField.onChange = { [weak self] in
            self?.nameGroup.setMessage(nil)
            if case .failed = self?.activity { self?.show(.resting) }
        }

        connection.action.onTap = { [weak self] in self?.runAction() }
        removeButton.onTap = { [weak self] in self?.remove() }
        cancelButton.onTap = { [weak self] in self?.cancelDiscardingChanges() }
        saveButton.onTap = { [weak self] in self?.save() }
        for case let button as AppButton in stops {
            button.isKeyboardFocusable = true
            button.onTab = { [weak self, weak button] in self?.step(from: button, by: 1) }
            button.onBacktab = { [weak self, weak button] in self?.step(from: button, by: -1) }
            button.onArrowRight = { [weak self, weak button] in self?.step(from: button, by: 1) }
            button.onArrowLeft = { [weak self, weak button] in self?.step(from: button, by: -1) }
        }
        nameField.onTab = { [weak self] in self?.step(from: self?.nameField.field, by: 1) }
        nameField.onBacktab = { [weak self] in self?.step(from: self?.nameField.field, by: -1) }
        if tileFields != nil { nameField.onArrowUp = nameField.onBacktab }
        nameField.onArrowDown = { [weak self] in self?.focus(self?.connection.action) }
        connection.action.onArrowUp = { [weak self] in self?.focus(self?.nameField.field) }
    }

    private var actionsBar: ModalActionBar {
        ModalActionBar(leading: [removeButton], trailing: [cancelButton, saveButton])
    }

    private func buildContent() -> NSStackView {
        let content = NSStackView(views: [header, nameGroup, connectionGroup, actionsBar])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = ChromeMetrics.Spacing.modalSectionGap
        content.edgeInsets = ChromeMetrics.Spacing.modalInsets
        content.translatesAutoresizingMaskIntoConstraints = false
        for view in content.arrangedSubviews {
            view.widthAnchor.constraint(
                equalTo: content.widthAnchor,
                constant: -(ChromeMetrics.Spacing.modalInsets.left + ChromeMetrics.Spacing.modalInsets.right)
            ).isActive = true
        }
        return content
    }

    private func step(from view: NSView?, by delta: Int) {
        focus(Self.stop(after: view, by: delta, in: stops))
    }

    // makeFirstResponder does not check acceptsFirstResponder, so it would focus a disabled button.
    static func stop(at view: NSView, in stops: [NSView]) -> NSView? {
        view.acceptsFirstResponder ? view : stop(after: view, by: 1, in: stops)
    }

    // The action is disabled while the machine connects or a change runs, and a disabled button refuses focus.
    static func stop(after view: NSView?, by delta: Int, in stops: [NSView]) -> NSView? {
        guard let view, var index = stops.firstIndex(where: { $0 === view }) else { return nil }
        for _ in stops.indices {
            index = (index + delta + stops.count) % stops.count
            if stops[index].acceptsFirstResponder { return stops[index] }
        }
        return nil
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
                if machine.state == .connected, self.machine.state != .connected, case .failed = self.activity {
                    self.activity = .resting
                }
                self.machine = machine
                self.showMachine()
            }
        }
    }

    private func showMachine() {
        guard login == nil else { return }
        let shown = MachineConnection.of(machine, bundledBuild: bundledBuild, activity: activity)
        connection.action.setTitle(shown.action.title)
        connection.action.isEnabled = shown.actionEnabled
        connection.show(
            word: shown.word, address: shown.address, line: shown.line,
            tone: shown.lineIsError ? .destructive : .muted, working: shown.isWorking)
        for button in [removeButton, saveButton] { button.isEnabled = !shown.holdsForm }
    }

    private func show(_ activity: MachineConnection.Activity) {
        self.activity = activity
        showMachine()
        lingering?()
        lingering = nil
        guard case .succeeded = activity else { return }
        lingering = clock.schedule(after: Motion.Linger.notice) { [weak self] in
            guard let self, case .succeeded = self.activity else { return }
            self.show(.resting)
        }
    }

    private var isBusyWithConnection: Bool {
        if case .working = activity { return true }
        return false
    }

    private func runAction() {
        switch MachineConnection.action(for: machine, bundledBuild: bundledBuild) {
        case .reconnect: reconnect()
        case .logIn: openLogIn()
        case .update: run(.update)
        }
    }

    // The setup card takes the form's place, so an unsaved name asks first, and the machine may change meanwhile.
    private func openLogIn() {
        guard running == nil, !isBusyWithConnection, !isDismissing else { return }
        if let page {
            guard login == nil else { return }
            for button in [removeButton, saveButton] { button.isEnabled = false }
            nameField.field.isEditable = false
            login = MachineSetupOverlay(
                actions: actions, machines: [], running: .logIn(machine: machine.name),
                placement: .connection(connection, page) { [weak self] reason in self?.endLogin(.failed(reason)) }
            ) { [weak self] in self?.endLogin(.resting) }
            login?.focusInitialResponder()
            return
        }
        let id = machine.id
        leave(through: { [weak self] in
            guard let self else { return }
            guard let current = self.lookUp(id) else { return self.cancelDiscardingChanges() }
            self.logIn(current)
        })
    }

    private func endLogin(_ result: MachineConnection.Activity) {
        login = nil
        connection.setPrompt(nil)
        nameField.field.isEditable = true
        show(result)
        if page?.owner?.isShowingOverlaidCard != true { focus(connection.action) }
    }

    private func reconnect() {
        guard running == nil, !isBusyWithConnection, !isDismissing else { return }
        let name = machine.name
        show(.working("Reconnecting…", holdsForm: false))
        actions.reconnect(name) { [weak self] failure in
            guard let self, case .working = self.activity, self.running == nil else { return }
            if let failure {
                return self.show(.failed("Couldn't reconnect to \(name): \(failure.localizedDescription)"))
            }
            self.show(.succeeded("Reconnected."))
        }
    }

    private func save() {
        guard running == nil, login == nil, !isDismissing, !confirm.isShowing,
            page?.owner?.isShowingOverlaidCard != true
        else { return }
        let name = enteredName
        guard !name.isEmpty else {
            nameGroup.setMessage("Enter a name.")
            return focus(nameField.field)
        }
        guard name != machine.name else {
            if let tileFields, tileFields.isEdited {
                tileFields.save()
                return cancelDiscardingChanges()
            }
            return cancel()
        }
        run(.rename(to: name)) { [weak self] in
            guard let self else { return }
            tileFields?.save()
            onDone(.renamed(name))
        }
    }

    private func remove() {
        guard running == nil, login == nil, !isDismissing, !confirm.isShowing else { return }
        if let owner = page?.owner {
            owner.ask(Self.removePrompt(named: machine.name)) { [weak self] accepted in
                guard let self, accepted else { return }
                self.run(.remove) { [weak self] in self?.onDone(.removed) }
            }
            return
        }
        confirm.present(
            ConfirmCard(
                Self.removePrompt(named: machine.name),
                onCancel: { [weak self] in self?.confirm.dismiss { self?.focus(self?.removeButton) } },
                onConfirm: { [weak self] in
                    self?.confirm.dismiss { self?.run(.remove) { self?.onDone(.removed) } }
                }))
    }

    private func run(_ change: FormChange, then done: (() -> Void)? = nil) {
        guard running == nil, !isDismissing else { return }
        let name = machine.name
        let button = button(for: change)
        show(.working(Self.progress(of: change, name: name), holdsForm: true))
        running = Task { [weak self, actions] in
            let failure: String?
            do {
                try await actions.change(change.machineChange, name)
                failure = nil
            } catch {
                failure = error.localizedDescription
            }
            guard let self, !Task.isCancelled else { return }
            self.running = nil
            if let failure {
                self.show(.failed(Self.failed(change, name: name, because: failure)))
                return self.focus(button)
            }
            self.show(Self.result(of: change).map { .succeeded($0) } ?? .resting)
            done?()
        }
    }

    private func button(for change: FormChange) -> AppButton {
        switch change {
        case .rename: saveButton
        case .update: connection.action
        case .remove: removeButton
        }
    }

    static func result(of change: FormChange) -> String? {
        switch change {
        case .update: "Updated."
        case .rename, .remove: nil
        }
    }

    static func progress(of change: FormChange, name: String) -> String {
        switch change {
        case .rename: "Renaming \(name)…"
        case .update: "Updating \(name). Its programs keep running."
        case .remove: "Removing \(name)…"
        }
    }

    static func failed(_ change: FormChange, name: String, because reason: String) -> String {
        switch change {
        case .rename: "Couldn't rename \(name): \(reason)"
        case .update: "Couldn't update \(name): \(reason)"
        case .remove: "Couldn't remove \(name): \(reason)"
        }
    }

    // The form logs in only through the setup card, which asks ssh's questions.
    enum FormChange {
        case rename(to: String)
        case update
        case remove

        var machineChange: MachineChange {
            switch self {
            case .rename(let name): .rename(to: name)
            case .update: .update
            case .remove: .remove
            }
        }
    }
}
