import AppKit
import ControlProtocol
import TerminalKit

final class AddMachineOverlay: ModalShell, ModalOverlay {
    private let makeSetup: (MachineSetup.Job) -> MachineSetup
    private let taken: Set<String>
    private let onAdded: (AddedMachine) -> Void
    private var setup: MachineSetup?
    private var display = AddMachineDisplay.of(.idle, target: "")

    private let header = ModalHeader(title: "Add Machine", chip: .host)
    private let targetField = SuggestionField(
        placeholder: "user@host", leading: .process(.host), font: ChromeType.font(.body, face: .mono))
    private lazy var targetGroup = LabeledField(caption: SectionCaption("Target"), control: targetField)
    private let nameField = FieldBox(placeholder: "Its name on this Mac")
    private lazy var nameGroup = LabeledField(caption: SectionCaption("Name"), control: nameField)
    private let messageLine = FormMessageLine()
    private let fingerprintLine = NSTextField(labelWithString: "")
    private let answerField = FieldBox(placeholder: "", hidesText: true)
    private let lingerNote = FormErrorLabel()
    private let lingerCommand = NSTextField(labelWithString: "")
    private let copyButton = AppButton(title: "Copy", variant: .muted)
    private lazy var lingerRow = NSStackView(views: [lingerCommand, copyButton])
    private let folderNote = FormErrorLabel()
    private let cancelButton = AppButton(title: "Cancel", variant: .secondary)
    private let primaryButton = ModalShell.submitButton(title: "Add")

    init(
        suggestions: @escaping () async -> [String], taken: Set<String>,
        makeSetup: @escaping (MachineSetup.Job) -> MachineSetup, onAdded: @escaping (AddedMachine) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.makeSetup = makeSetup
        self.taken = taken
        self.onAdded = onAdded
        super.init(width: ChromeMetrics.Modal.compact, onCancel: onCancel, onDismiss: nil)
        embed(buildContent())
        show(.idle)
        Task { [weak self] in
            let found = await suggestions()
            self?.targetField.setSuggestions(found)
        }
    }

    convenience init(
        actions: MachineFormOverlay.Actions, machines: [TerminalKit.Machine], onClose: @escaping () -> Void
    ) {
        let added = Set(machines.map(\.target))
        let remoteHosts = GeneralConfig.current.sshHosts.map(\.alias)
        self.init(
            suggestions: { await MachineTargets.load(remoteHosts: remoteHosts, added: added) }, taken: added,
            makeSetup: actions.setup, onAdded: { _ in onClose() }, onCancel: onClose)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func owns(_ chord: Chord) -> Bool { chord == Self.submitChord }

    override var hasUnsavedChanges: Bool {
        display.editsFields && !(enteredTarget.isEmpty && enteredName.isEmpty)
    }

    func focusInitialResponder() {
        if let card = confirm.card { return card.focusInitialResponder() }
        window?.makeFirstResponder(targetField.field)
    }

    override func reapplyTheme() {
        super.reapplyTheme()
        applyInk()
    }

    static func targetProblem(_ target: String, taken: Set<String>) -> String? {
        if target.isEmpty { return "Enter a target." }
        if target.contains(where: \.isWhitespace) { return "Can't contain spaces." }
        if target.hasPrefix("-") { return "Can't start with -." }
        return taken.contains(target) ? "Already added." : nil
    }

    private var enteredTarget: String { targetField.text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var enteredName: String { nameField.text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var stops: [NSView] {
        var stops: [NSView] = display.editsFields ? [targetField.field, nameField.field] : []
        if display.asksSecret { stops.append(answerField.field) }
        if display.lingerCommand != nil { stops.append(copyButton) }
        if display.offersCancel { stops.append(cancelButton) }
        return stops + [primaryButton]
    }

    private func buildContent() -> NSStackView {
        targetField.onChange = { [weak self] in self?.edited(self?.targetGroup) }
        targetField.onEnter = { [weak self] in self?.focus(self?.nameField.field) }
        targetField.onArrowDown = { [weak self] in self?.focus(self?.nameField.field) }
        targetField.onSubmit = { [weak self] in self?.primary() }
        targetField.onTab = { [weak self] in self?.step(from: self?.targetField.field, by: 1) }
        targetField.onBacktab = { [weak self] in self?.step(from: self?.targetField.field, by: -1) }
        nameField.onChange = { [weak self] in self?.edited(self?.nameGroup) }
        nameField.onEnter = { [weak self] in self?.primary() }
        nameField.onSubmit = { [weak self] in self?.primary() }
        nameField.onArrowUp = { [weak self] in self?.focus(self?.targetField.field) }
        nameField.onTab = { [weak self] in self?.step(from: self?.nameField.field, by: 1) }
        nameField.onBacktab = { [weak self] in self?.step(from: self?.nameField.field, by: -1) }
        answerField.onEnter = { [weak self] in self?.primary() }
        answerField.onSubmit = { [weak self] in self?.primary() }
        answerField.onTab = { [weak self] in self?.step(from: self?.answerField.field, by: 1) }
        answerField.onBacktab = { [weak self] in self?.step(from: self?.answerField.field, by: -1) }

        copyButton.onTap = { [weak self] in self?.copyLingerCommand() }
        cancelButton.onTap = { [weak self] in self?.cancelOrDecline() }
        primaryButton.onTap = { [weak self] in self?.primary() }
        for button in [copyButton, cancelButton, primaryButton] {
            button.isKeyboardFocusable = true
            button.onTab = { [weak self, weak button] in self?.step(from: button, by: 1) }
            button.onBacktab = { [weak self, weak button] in self?.step(from: button, by: -1) }
        }
        cancelButton.onArrowRight = { [weak self] in self?.focus(self?.primaryButton) }
        primaryButton.onArrowLeft = { [weak self] in self?.focus(self?.cancelButton) }

        fingerprintLine.font = ChromeType.font(.small, face: .mono)
        fingerprintLine.maximumNumberOfLines = 2
        lingerCommand.font = ChromeType.font(.small, face: .mono)
        lingerCommand.isSelectable = true
        lingerCommand.lineBreakMode = .byTruncatingMiddle
        lingerCommand.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        lingerRow.orientation = .horizontal
        lingerRow.alignment = .centerY
        lingerRow.spacing = ChromeMetrics.Spacing.s8
        for note in [lingerNote, folderNote] { note.show("", tone: .muted) }
        applyInk()

        let footer = ModalActionBar(trailing: [cancelButton, primaryButton])
        let content = NSStackView(
            views: [
                header, targetGroup, nameGroup, messageLine, fingerprintLine, answerField, lingerNote, lingerRow,
                folderNote, footer,
            ])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = ChromeMetrics.Spacing.modalSectionGap
        content.edgeInsets = ChromeMetrics.Spacing.modalInsets
        content.detachesHiddenViews = true
        content.translatesAutoresizingMaskIntoConstraints = false
        for view in content.arrangedSubviews {
            view.widthAnchor.constraint(
                equalTo: content.widthAnchor,
                constant: -(ChromeMetrics.Spacing.modalInsets.left + ChromeMetrics.Spacing.modalInsets.right)
            ).isActive = true
        }
        return content
    }

    private func applyInk() {
        let chrome = Theme.current.chrome
        fingerprintLine.textColor = chrome.ink(.normal)
        lingerCommand.textColor = chrome.ink(.normal)
        messageLine.reapplyTheme()
    }

    private func step(from view: NSView?, by delta: Int) {
        let stops = stops
        guard let view, let index = stops.firstIndex(where: { $0 === view }) else { return }
        focus(stops[(index + delta + stops.count) % stops.count])
    }

    private func edited(_ group: LabeledField?) {
        group?.setMessage(nil)
        guard setup?.isRunning != true else { return }
        show(.idle)
    }

    private func primary() {
        guard !isDismissing, !confirm.isShowing, display.primaryEnabled || display.primary == .add else { return }
        switch display.primary {
        case .add: add()
        case .trust, .proceed: setup?.trustHostKey()
        case .answer: submitAnswer()
        case .done: finish()
        }
    }

    private func add() {
        guard display.editsFields, setup?.isRunning != true else { return }
        let target = enteredTarget
        if let problem = Self.targetProblem(target, taken: taken) {
            targetGroup.setMessage(problem)
            return focus(targetField.field)
        }
        targetField.closeList()
        let setup = makeSetup(.add(target: target, name: enteredName.isEmpty ? nil : enteredName))
        setup.onChange = { [weak self] state in self?.show(state) }
        self.setup = setup
        setup.start()
    }

    private func submitAnswer() {
        let answer = AskpassAnswer(answerField.text)
        answerField.setText("")
        setup?.answer(answer)
    }

    private func cancelOrDecline() {
        if case .asking = setup?.state { return setup?.decline() ?? () }
        setup?.cancel()
        cancelDiscardingChanges()
    }

    private func finish() {
        guard case .done(.added(let machine)) = setup?.state else { return }
        onAdded(machine)
    }

    private func copyLingerCommand() {
        guard let command = display.lingerCommand else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
    }

    private func show(_ state: MachineSetup.State) {
        let wasEditing = display.editsFields
        display = AddMachineDisplay.of(state, target: enteredTarget)
        if display.closes, case .done(.added(let machine)) = state { return onAdded(machine) }
        switch display.line {
        case .none: messageLine.clear()
        case .progress(let text): messageLine.showProgress(text)
        case .message(let text, let tone): messageLine.show(text, tone: tone)
        }
        fingerprintLine.stringValue = display.fingerprint ?? ""
        fingerprintLine.isHidden = display.fingerprint == nil
        answerField.isHidden = !display.asksSecret
        if case .asking(let question, _) = state { answerField.field.setAccessibilityLabel(question.prompt.headline) }
        lingerNote.stringValue = display.lingerNote ?? ""
        lingerNote.isHidden = display.lingerNote == nil
        lingerCommand.stringValue = display.lingerCommand ?? ""
        lingerRow.isHidden = display.lingerCommand == nil
        folderNote.stringValue = display.folderNote ?? ""
        folderNote.isHidden = display.folderNote == nil
        for field in [targetField.field, nameField.field] {
            field.isEditable = display.editsFields
            field.isSelectable = display.editsFields
        }
        cancelButton.isHidden = !display.offersCancel
        primaryButton.setTitle(display.primary.title)
        primaryButton.isEnabled = display.primaryEnabled
        if case .offeringInstall(let refused) = state { offerInstall(refused) }
        refocus(after: state, wasEditing: wasEditing)
    }

    private func refocus(after state: MachineSetup.State, wasEditing: Bool) {
        switch state {
        case .asking: focus(display.asksSecret ? answerField.field : primaryButton)
        case .done: focus(primaryButton)
        case .failed: focus(targetField.field)
        case .idle where !wasEditing: focus(targetField.field)
        default: break
        }
    }

    private func offerInstall(_ refused: MachineRefused) {
        guard confirm.card == nil else { return }
        confirm.present(
            ConfirmCard(
                MachineSetup.installPrompt(for: refused, target: enteredTarget),
                onCancel: { [weak self] in self?.confirm.dismiss { self?.setup?.cancel() } },
                onConfirm: { [weak self] in self?.confirm.dismiss { self?.setup?.install() } }))
    }

    var displayForTesting: AddMachineDisplay { display }
    var targetFieldForTesting: SuggestionField { targetField }
    var nameFieldForTesting: FieldBox { nameField }
    var answerFieldForTesting: FieldBox { answerField }
    var primaryButtonForTesting: AppButton { primaryButton }
    var cancelButtonForTesting: AppButton { cancelButton }
    var messageForTesting: String? { messageLine.message }
}
