import AppKit
import TerminalKit

// The machine form used by the Settings page. Standalone cards keep their own shell, while this view owns only the editor.
final class SettingsMachineEditor: NSView, ThemeReapplying {
    typealias Actions = MachineFormOverlay.Actions

    private var machine: TerminalKit.Machine
    private let actions: Actions
    private let lookUp: (String) -> TerminalKit.Machine?
    private let onLogIn: (TerminalKit.Machine, String) -> Void
    private let onSaved: () -> Void
    private let onRemoved: () -> Void
    private let onBack: () -> Void
    private var running: Task<Void, Never>?
    private var observer: NSObjectProtocol?
    private var bundledBuild: String?
    private var activity = MachineConnection.Activity.resting
    private lazy var confirm = ConfirmSlot(over: self)

    private let backButton = AppButton(title: "Back", variant: .secondary)
    private let header = ModalHeader(title: "Edit Machine", chip: .host)
    private let nameField = FieldBox(placeholder: "Its name on this Mac")
    private lazy var nameGroup = LabeledField(caption: SectionCaption("Name"), control: nameField)
    private let connection = ConnectionBox()
    private lazy var connectionGroup = LabeledField(caption: SectionCaption("Connection"), control: connection)
    private let removeButton = AppButton(title: "Remove", variant: .destructive)
    private let cancelButton = AppButton(title: "Cancel", variant: .secondary)
    private let saveButton = ModalShell.submitButton(title: "Save")
    private lazy var editorActionBar = ModalActionBar(leading: [removeButton], trailing: [cancelButton, saveButton])
    private lazy var detailHeader = FormCard.insetRow(makeHeaderView())

    init(
        machine: TerminalKit.Machine, actions: Actions, draftName: String? = nil,
        lookUp: @escaping (String) -> TerminalKit.Machine?,
        onLogIn: @escaping (TerminalKit.Machine, String) -> Void, onSaved: @escaping () -> Void,
        onRemoved: @escaping () -> Void, onBack: @escaping () -> Void
    ) {
        self.machine = machine
        self.actions = actions
        self.lookUp = lookUp
        self.onLogIn = onLogIn
        self.onSaved = onSaved
        self.onRemoved = onRemoved
        self.onBack = onBack
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        addSubview(buildContent(draftName: draftName))
        NSLayoutConstraint.activate([
            subviews[0].leadingAnchor.constraint(equalTo: leadingAnchor),
            subviews[0].trailingAnchor.constraint(equalTo: trailingAnchor),
            subviews[0].topAnchor.constraint(equalTo: topAnchor),
            subviews[0].bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        observer = NotificationCenter.default.addObserver(forName: .machinesDidChange, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.refreshMachine() }
        }
        Task { [weak self, actions] in
            self?.bundledBuild = await actions.bundledBuild()
            self?.showMachine()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    isolated deinit {
        observer.map(NotificationCenter.default.removeObserver)
        running?.cancel()
    }

    var hasUnsavedChanges: Bool { enteredName != machine.name }
    var machineID: String { machine.id }
    var isBusy: Bool { running != nil }
    var isConfirmShowing: Bool { confirm.isShowing }
    var detailStops: [NSView] {
        [backButton, nameField.field, connection.action, removeButton, cancelButton, saveButton]
    }
    var detailHeaderView: NSView { detailHeader }
    var actionBar: ModalActionBar { editorActionBar }

    func focusInitialResponder() { window?.makeFirstResponder(nameField.field) }

    func reapplyTheme() {
        CardChrome.reapplyTheme(to: self)
        connection.reapplyTheme()
    }

    private var enteredName: String { nameField.text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func buildContent(draftName: String?) -> NSView {
        backButton.onTap = { [weak self] in self?.requestBack() }
        nameField.setText(draftName ?? machine.name)
        nameField.onChange = { [weak self] in self?.nameGroup.setMessage(nil) }
        nameField.onSubmit = { [weak self] in self?.save() }
        nameField.onEnter = { [weak self] in self?.save() }
        connection.action.onTap = { [weak self] in self?.runAction() }
        removeButton.onTap = { [weak self] in self?.remove() }
        cancelButton.onTap = { [weak self] in self?.onBackDiscardingChanges() }
        saveButton.onTap = { [weak self] in self?.save() }
        for button in [backButton, connection.action, removeButton, cancelButton, saveButton] {
            button.isKeyboardFocusable = true
            button.onTab = { [weak self, weak button] in self?.step(from: button, by: 1) }
            button.onBacktab = { [weak self, weak button] in self?.step(from: button, by: -1) }
            button.onArrowRight = { [weak self, weak button] in self?.step(from: button, by: 1) }
            button.onArrowLeft = { [weak self, weak button] in self?.step(from: button, by: -1) }
        }
        nameField.onTab = { [weak self] in self?.step(from: self?.nameField.field, by: 1) }
        nameField.onBacktab = { [weak self] in self?.step(from: self?.nameField.field, by: -1) }
        nameField.onArrowLeft = { [weak self] in self?.requestBack() }
        nameField.onArrowDown = { [weak self] in self?.focus(self?.connection.action) }
        connection.action.onArrowUp = { [weak self] in self?.focus(self?.nameField.field) }

        let content = NSStackView(views: [nameGroup, connectionGroup])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = ChromeMetrics.Spacing.modalSectionGap
        content.translatesAutoresizingMaskIntoConstraints = false
        return SettingsDetail.scroll(for: content)
    }

    private func makeHeaderView() -> NSView {
        let stack = NSStackView(views: [backButton, header])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = ChromeMetrics.Spacing.modalSectionGap
        stack.translatesAutoresizingMaskIntoConstraints = false
        backButton.setContentHuggingPriority(.required, for: .horizontal)
        header.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return stack
    }

    private func step(from view: NSView?, by delta: Int) {
        guard let view, let index = detailStops.firstIndex(where: { $0 === view }) else { return }
        let next = (index + delta + detailStops.count) % detailStops.count
        guard detailStops[next].acceptsFirstResponder else { return step(from: detailStops[next], by: delta) }
        focus(detailStops[next])
    }

    private func focus(_ view: NSView?) {
        guard let view else { return }
        window?.makeFirstResponder(view)
    }

    private func refreshMachine() {
        guard let current = lookUp(machine.id) else { return }
        if current.name != machine.name, enteredName == machine.name { nameField.setText(current.name) }
        if current.state == .connected, machine.state != .connected, case .failed = activity {
            activity = .resting
        }
        machine = current
        showMachine()
    }

    private func showMachine() {
        let shown = MachineConnection.of(machine, bundledBuild: bundledBuild, activity: activity)
        connection.action.setTitle(shown.action.title)
        connection.action.isEnabled = shown.actionEnabled
        connection.show(
            word: shown.word, address: shown.address, line: shown.line,
            tone: shown.lineIsError ? .destructive : .muted, working: shown.isWorking)
        for button in [removeButton, saveButton] { button.isEnabled = !shown.holdsForm }
    }

    private func runAction() {
        switch MachineConnection.action(for: machine, bundledBuild: bundledBuild) {
        case .reconnect:
            let name = machine.name
            activity = .working("Reconnecting…", holdsForm: false)
            showMachine()
            actions.reconnect(name) { [weak self] failure in
                guard let self else { return }
                if let failure {
                    activity = .failed("Couldn't reconnect to \(name): \(failure.localizedDescription)")
                } else {
                    activity = .succeeded("Reconnected.")
                }
                showMachine()
            }
        case .logIn: onLogIn(machine, enteredName)
        case .update: run(.update)
        }
    }

    private func save() {
        guard !isBusy else { return }
        let name = enteredName
        guard !name.isEmpty else {
            nameGroup.setMessage("Enter a name.")
            return focus(nameField.field)
        }
        guard name != machine.name else { return onSaved() }
        run(.rename(to: name), done: onSaved)
    }

    private func remove() {
        guard !confirm.isShowing else { return }
        confirm.present(
            ConfirmCard(
                MachineFormOverlay.removePrompt(named: machine.name),
                onCancel: { [weak self] in self?.confirm.dismiss { self?.focus(self?.removeButton) } },
                onConfirm: { [weak self] in self?.confirm.dismiss { self?.run(.remove, done: self?.onRemoved) } }))
    }

    private func onBackDiscardingChanges() {
        guard !isBusy else { return }
        onBack()
    }

    func requestBack() {
        guard !isBusy else { return }
        guard hasUnsavedChanges, !confirm.isShowing else { return onBack() }
        confirm.present(
            ConfirmCard(
                .unsavedChanges,
                onCancel: { [weak self] in self?.confirm.dismiss { self?.focus(self?.nameField.field) } },
                onConfirm: { [weak self] in
                    guard let self else { return }
                    self.confirm.dismiss(then: self.onBack)
                }))
    }

    private func run(_ change: MachineFormOverlay.FormChange, done: (() -> Void)? = nil) {
        guard running == nil else { return }
        let name = machine.name
        activity = .working(MachineFormOverlay.progress(of: change, name: name), holdsForm: true)
        showMachine()
        running = Task { [weak self, actions] in
            do {
                try await actions.change(change.machineChange, name)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.running = nil
                self.activity = .failed(
                    MachineFormOverlay.failed(change, name: name, because: error.localizedDescription))
                self.showMachine()
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.running = nil
            self.activity = MachineFormOverlay.result(of: change).map { .succeeded($0) } ?? .resting
            self.showMachine()
            done?()
        }
    }
}
