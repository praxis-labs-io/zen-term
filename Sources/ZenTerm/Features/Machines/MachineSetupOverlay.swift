import AppKit
import ControlProtocol
import TerminalKit
import ZenTermCore

// The card a machine setup runs in: Add Machine with its fields, or a Log In or Update that starts as it opens.
final class MachineSetupOverlay: ModalShell, ModalOverlay {
    enum Purpose {
        case add(taken: Set<String>, suggestions: () async -> [String])
        case run(MachineSetup.Job)
        // A setup its caller started and holds, which outlives the card.
        case answer(MachineSetup)
    }

    enum Placement {
        case standalone
        case page(SettingsEditorPage)
        case connection(ConnectionBox, SettingsEditorPage, failed: (String) -> Void)

        var page: SettingsEditorPage? {
            switch self {
            case .standalone: nil
            case .page(let page), .connection(_, let page, _): page
            }
        }
    }

    private let placement: Placement
    private let purpose: Purpose
    private let editsAttempt: Bool
    private let makeSetup: (MachineSetup.Job) -> MachineSetup?
    private let onAdded: (AddedMachine) -> Void
    private let onClose: () -> Void
    private var setup: MachineSetup?
    private var observation: MachineSetup.Observation?
    private var display = MachineSetupDisplay()
    private lazy var loginProgress = MachineLoginProgress()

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
        purpose: Purpose, placement: Placement = .standalone, draft: MachineAdd? = nil,
        makeSetup: @escaping (MachineSetup.Job) -> MachineSetup?,
        onAdded: @escaping (AddedMachine) -> Void, onCancel: @escaping () -> Void
    ) {
        self.placement = placement
        self.purpose = purpose
        editsAttempt = draft != nil
        self.makeSetup = makeSetup
        self.onAdded = onAdded
        onClose = onCancel
        super.init(
            width: ChromeMetrics.Modal.compact, onCancel: Self.leaving(purpose, through: onCancel), onDismiss: nil)
        buildContent()
        switch purpose {
        case .add(_, let suggestions):
            if let draft {
                targetField.setText(draft.target)
                nameField.setText(draft.name ?? "")
            }
            show(.idle)
            Task { [weak self] in
                let found = await suggestions()
                self?.targetField.setSuggestions(found)
            }
        case .run:
            start()
        case .answer(let setup):
            follow(setup)
            show(setup.state)
        }
    }

    convenience init(answering setup: MachineSetup, onClose: @escaping () -> Void) {
        self.init(
            purpose: .answer(setup), makeSetup: { _ in setup }, onAdded: { _ in onClose() }, onCancel: onClose)
    }

    convenience init(
        actions: MachineFormOverlay.Actions, machines: [TerminalKit.Machine], running job: MachineSetup.Job? = nil,
        placement: Placement = .standalone, onClose: @escaping () -> Void
    ) {
        let added = Set(machines.map(\.target))
        let configRoot = ConfigLoader.defaultRoot
        let purpose =
            job.map(Purpose.run)
            ?? .add(taken: added) { await MachineTargets.load(added: added, configRoot: configRoot) }
        self.init(
            purpose: purpose, placement: placement, makeSetup: actions.setup,
            onAdded: { _ in onClose() }, onCancel: onClose)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func owns(_ chord: KeyChord) -> Bool { chord == Self.submitChord }

    override var hasUnsavedChanges: Bool {
        guard isAdding, !enteredTarget.isEmpty || !enteredName.isEmpty else { return false }
        if case .done = setup?.state { return false }
        return display.editsFields || placement.page != nil
    }

    var isActive: Bool { setup?.isRunning == true }

    func stopIfNeeded() {
        if setup?.canStop == true { setup?.cancel() }
    }

    // An install or update cannot be stopped mid-step, so the card stays until it ends.
    override var isBusy: Bool { setup?.isRunning == true && setup?.canStop == false }

    override func cancel() {
        guard setup?.isRunning == true else { return super.cancel() }
        stopOrDecline()
    }

    // A click beside the card ends a login or connect as Cancel does, and never answers ssh's question.
    override func dismiss() {
        guard setup?.isRunning == true else { return super.dismiss() }
        if setup?.canStop == true { stopOrDecline() }
    }

    // The window can take the card down another way, such as another card taking its place.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window == nil else { return }
        if isAnswering { return onClose() }
        if setup?.canStop == true { setup?.cancel() }
    }

    // Reported before the card is gone, so nobody closes what takes its place.
    override func animateOut(completion: @escaping () -> Void) {
        super.animateOut(completion: completion)
        if isAnswering { onClose() }
    }

    override func windowWillTearDown() {
        super.windowWillTearDown()
        if isAnswering { onClose() }
    }

    func focusInitialResponder() {
        if let card = confirm.card { return card.focusInitialResponder() }
        if display.asksSecret { return focus(answerField.field) }
        focus(isAdding ? targetField.field : cancelButton)
    }

    override func focus(_ view: NSView?) {
        guard let view else { return }
        view.window?.makeFirstResponder(view)
    }

    override func reapplyTheme() {
        super.reapplyTheme()
        applyInk()
    }

    static func nameProblem(_ name: String) -> String? {
        guard !name.isEmpty else { return nil }
        guard name.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]{0,31}$", options: .regularExpression) != nil else {
            return "Use 1–32 letters (A–Z), numbers, periods, hyphens or underscores. Start with a letter or number."
        }
        if name.lowercased().range(of: "^t[1-9][0-9bcdfghjkmnpqrstvwxyz]*$", options: .regularExpression) != nil {
            return "Names like t7 are reserved for panes. Choose another name."
        }
        return nil
    }

    static func targetProblem(_ target: String, taken: Set<String>) -> String? {
        if target.isEmpty { return "Enter a target." }
        if target.contains(where: \.isWhitespace) { return "Can't contain spaces." }
        if target.hasPrefix("-") { return "Can't start with -." }
        let address = target.hasPrefix("ssh://") ? target.dropFirst("ssh://".count) : target[...]
        let host = address.lastIndex(of: "@").map { address[address.index(after: $0)...] } ?? address
        if host.isEmpty || (host.hasPrefix(":") && !host.hasPrefix("::")) {
            return address.contains("@") ? "Enter a hostname after @." : "Enter a hostname."
        }
        if let problem = portProblem(host) { return problem }
        return taken.contains(MachineAdd.storedTarget(target)) ? "Already added." : nil
    }

    private static func portProblem(_ host: Substring) -> String? {
        // Only a colon outside an IPv6 literal introduces a port.
        let suffix = host.lastIndex(of: "]").map { host[host.index(after: $0)...] } ?? host
        guard let colon = suffix.firstIndex(of: ":"), colon == suffix.lastIndex(of: ":") else { return nil }
        let port = suffix[suffix.index(after: colon)...]
        guard !port.isEmpty, port.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            return "The port must be a number."
        }
        guard let number = UInt16(port), number > 0 else { return "Enter a port between 1 and 65535." }
        return nil
    }

    private static func job(for purpose: Purpose, target: String, name: String = "") -> MachineSetup.Job {
        switch purpose {
        case .add: .add(target: target, name: name.isEmpty ? nil : name)
        case .run(let job): job
        case .answer(let setup): setup.job
        }
    }

    // An install offer has no run to stop, so a setup that outlives the card is told no before the card closes.
    private static func leaving(_ purpose: Purpose, through exit: @escaping () -> Void) -> () -> Void {
        guard case .answer(let setup) = purpose else { return exit }
        return {
            if setup.state.needsPerson { setup.cancel() }
            exit()
        }
    }

    private var isAdding: Bool {
        if case .add = purpose { return true }
        return false
    }

    private var isAnswering: Bool {
        if case .answer = purpose { return true }
        return false
    }

    private var offersInstallInline: Bool { placement.page != nil || isAnswering }

    // An add always reads the fields, so a retry after an edit asks for what the fields now say.
    private var job: MachineSetup.Job {
        Self.job(for: purpose, target: enteredTarget, name: enteredName)
    }

    private var enteredTarget: String { targetField.text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var enteredName: String { nameField.text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var stops: [NSView] {
        var stops: [NSView] = isAdding && display.editsFields ? [targetField.field, nameField.field] : []
        if display.asksSecret { stops.append(answerField.field) }
        if display.lingerCommand != nil { stops.append(copyButton) }
        if display.offersCancel { stops.append(cancelButton) }
        if let page = placement.page { stops.insert(page.back, at: 0) }
        if !primaryButton.isHidden { stops.append(primaryButton) }
        return stops
    }

    private func buildContent() {
        targetField.onChange = { [weak self] in self?.edited(self?.targetGroup) }
        targetField.onEnter = { [weak self] in self?.move(to: self?.nameField.field) }
        targetField.onArrowDown = { [weak self] in self?.move(to: self?.nameField.field) }
        targetField.onSubmit = { [weak self] in self?.primary(byKey: true) }
        targetField.onTab = { [weak self] in self?.step(from: self?.targetField.field, by: 1) }
        targetField.onBacktab = { [weak self] in self?.step(from: self?.targetField.field, by: -1) }
        nameField.onChange = { [weak self] in self?.edited(self?.nameGroup) }
        nameField.onEnter = { [weak self] in self?.primary(byKey: true) }
        nameField.onSubmit = { [weak self] in self?.primary(byKey: true) }
        nameField.onArrowUp = { [weak self] in self?.move(to: self?.targetField.field) }
        nameField.onTab = { [weak self] in self?.step(from: self?.nameField.field, by: 1) }
        nameField.onBacktab = { [weak self] in self?.step(from: self?.nameField.field, by: -1) }
        answerField.onEnter = { [weak self] in self?.primary(byKey: true) }
        answerField.onSubmit = { [weak self] in self?.primary(byKey: true) }
        answerField.onEscape = { [weak self] in self?.cancel() }
        answerField.onTab = { [weak self] in self?.step(from: self?.answerField.field, by: 1) }
        answerField.onBacktab = { [weak self] in self?.step(from: self?.answerField.field, by: -1) }

        copyButton.onTap = { [weak self] in self?.copyLingerCommand() }
        cancelButton.onTap = { [weak self] in self?.cancelOrDecline() }
        primaryButton.onTap = { [weak self] in self?.primary(byKey: false) }
        for button in [copyButton, cancelButton, primaryButton] {
            button.isKeyboardFocusable = true
            button.onTab = { [weak self, weak button] in self?.step(from: button, by: 1) }
            button.onBacktab = { [weak self, weak button] in self?.step(from: button, by: -1) }
        }
        cancelButton.onArrowRight = { [weak self] in self?.move(to: self?.primaryButton) }
        primaryButton.onArrowLeft = { [weak self] in self?.move(to: self?.cancelButton) }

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
        targetGroup.isHidden = !isAdding
        nameGroup.isHidden = !isAdding
        applyInk()

        let footer = ModalActionBar(trailing: [cancelButton, primaryButton])
        let fields: [NSView] = [
            targetGroup, nameGroup, messageLine, fingerprintLine, answerField, lingerNote, lingerRow, folderNote,
        ]
        switch placement {
        case .page(let page):
            page.back.onArrowLeft = { [weak page] in page?.exitToNav() }
            page.back.onTab = { [weak self, weak page] in self?.step(from: page?.back, by: 1) }
            page.back.onBacktab = { [weak self, weak page] in self?.step(from: page?.back, by: -1) }
            page.install(fields: fields, footer: footer)
            return
        case .connection(let box, _, _):
            let controls = FormCard.verticalStack(
                [messageLine, fingerprintLine, answerField], spacing: ChromeMetrics.Spacing.s8)
            controls.detachesHiddenViews = true
            controls.translatesAutoresizingMaskIntoConstraints = false
            box.setPrompt(controls, actions: footer)
            return
        case .standalone: break
        }
        let title = MachineSetupDisplay.title(of: Self.job(for: purpose, target: ""), namingTarget: isAnswering)
        let header = ModalHeader(title: editsAttempt ? "Edit Machine" : title)
        let content = NSStackView(views: [header] + fields + [footer])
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
        embed(content)
    }

    private func applyInk() {
        let chrome = Theme.current.chrome
        fingerprintLine.textColor = chrome.ink(.normal)
        lingerCommand.textColor = chrome.ink(.normal)
        messageLine.reapplyTheme()
    }

    // makeFirstResponder focuses a disabled or hidden button, so an arrow checks first.
    private func move(to view: NSView?) {
        guard let view, Self.canMove(to: view, in: stops) else { return }
        focus(view)
    }

    static func canMove(to view: NSView, in stops: [NSView]) -> Bool {
        view.acceptsFirstResponder && stops.contains(view)
    }

    private func step(from view: NSView?, by delta: Int) {
        focus(MachineFormOverlay.stop(after: view, by: delta, in: stops))
    }

    private func edited(_ group: LabeledField?) {
        guard setup?.isRunning != true else { return }
        if group === targetGroup {
            targetGroup.setMessage(enteredTarget.isEmpty ? nil : Self.targetProblem(enteredTarget, taken: taken))
        } else if group === nameGroup {
            nameGroup.setMessage(Self.nameProblem(enteredName))
        }
        show(.idle)
    }

    private func primary(byKey: Bool) {
        guard !isDismissing, !confirm.isShowing, !byKey || display.primary.takesReturn else { return }
        switch display.primary {
        case .start: start()
        case .trust, .proceed: setup?.trustHostKey()
        case .answer: submitAnswer()
        case .install: setup?.install()
        case .done: finish()
        }
    }

    private func start() {
        guard display.editsFields || setup == nil, setup?.isRunning != true else { return }
        if isAdding, let problem = Self.targetProblem(enteredTarget, taken: taken) {
            targetGroup.setMessage(problem)
            return focus(targetField.field)
        }
        if isAdding, let problem = Self.nameProblem(enteredName) {
            nameGroup.setMessage(problem)
            return focus(nameField.field)
        }
        targetField.closeList()
        guard let setup = makeSetup(job) else { return }
        follow(setup)
        setup.start()
    }

    // A card on its way out would take the keyboard from the one after it.
    private func follow(_ setup: MachineSetup) {
        observation = setup.observe { [weak self] state in
            guard let self, !self.isDismissing else { return }
            guard case .connection = self.placement else { return self.show(state) }
            self.loginProgress.receive(state) { [weak self] in self?.show($0) }
        }
        self.setup = setup
    }

    private var installTarget: String {
        if case .logIn(let machine) = setup?.job { return machine }
        guard case .add(let target, _) = setup?.job else { return enteredTarget }
        return target
    }

    private var taken: Set<String> {
        guard case .add(let taken, _) = purpose else { return [] }
        return taken
    }

    private func submitAnswer() {
        let answer = AskpassAnswer(answerField.text)
        answerField.setText("")
        setup?.answer(answer)
    }

    private func decline() {
        setup?.decline()
    }

    private func cancelOrDecline() {
        guard setup?.isRunning == true else { return cancelDiscardingChanges() }
        stopOrDecline()
    }

    // A login or connect stops with its ssh and the card closes; an install or update only declines its question.
    private func stopOrDecline() {
        guard setup?.canStop == true else {
            if case .asking = setup?.state { decline() }
            return
        }
        setup?.cancel()
        cancelDiscardingChanges()
    }

    private func finish() {
        guard case .done(.added(let machine)) = setup?.state else { return }
        onAdded(machine)
    }

    private func copyLingerCommand() {
        guard let command = display.lingerCommand else { return }
        NSPasteboard.general.replaceContents(with: command)
    }

    private func show(_ state: MachineSetup.State) {
        let wasEditing = display.editsFields
        display = MachineSetupDisplay.of(state, job: job, inline: offersInstallInline)
        if case .done = state, isAdding { placement.page?.owner?.cancelPendingQuestion() }
        if display.closes, case .done(let outcome) = state {
            guard case .added(let machine) = outcome else { return onClose() }
            return onAdded(machine)
        }
        if case .connection(_, _, let failed) = placement {
            primaryButton.isHidden = !display.primaryEnabled
            if case .failed = state, case .message(let reason, _) = display.line { return failed(reason) }
        }
        switch display.line {
        case .none: messageLine.clear()
        case .progress(let text): messageLine.showProgress(text)
        case .message(let text, let tone): messageLine.show(text, tone: tone)
        }
        fingerprintLine.stringValue = display.fingerprint ?? ""
        fingerprintLine.isHidden = display.fingerprint == nil
        answerField.isHidden = !display.asksSecret
        if !display.asksSecret { answerField.setText("") }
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
        cancelButton.isEnabled = display.cancelEnabled
        primaryButton.setTitle(editsAttempt && display.editsFields ? "Save & Retry" : display.primary.title)
        primaryButton.isEnabled = display.primaryEnabled
        primaryButton.keyEquivalent = display.primary.takesReturn ? "\r" : ""
        if case .offeringInstall(let refused) = state, !offersInstallInline { offerInstall(refused) }
        guard placement.page?.owner?.isShowingOverlaidCard != true else { return }
        refocus(after: state, wasEditing: wasEditing)
    }

    private func refocus(after state: MachineSetup.State, wasEditing: Bool) {
        switch state {
        case .asking: focus(display.asksSecret ? answerField.field : cancelButton)
        case .offeringInstall where offersInstallInline: focus(cancelButton)
        case .done: focus(primaryButton)
        case .failed: focus(isAdding ? targetField.field : primaryButton)
        case .idle where !wasEditing: focus(isAdding ? targetField.field : primaryButton)
        default: break
        }
    }

    private func offerInstall(_ refused: MachineRefused) {
        guard confirm.card == nil else { return }
        confirm.present(
            ConfirmCard(
                MachineSetup.installPrompt(for: refused, target: installTarget),
                onCancel: { [weak self] in self?.confirm.dismiss { self?.setup?.cancel() } },
                onConfirm: { [weak self] in self?.confirm.dismiss { self?.setup?.install() } }))
    }

    var targetFieldForTesting: SuggestionField { targetField }
    var nameFieldForTesting: FieldBox { nameField }
    var answerFieldForTesting: FieldBox { answerField }
    var primaryButtonForTesting: AppButton { primaryButton }
    var cancelButtonForTesting: AppButton { cancelButton }
    var messageForTesting: String? { messageLine.message }
    func pressReturnForTesting() { primary(byKey: true) }
}
