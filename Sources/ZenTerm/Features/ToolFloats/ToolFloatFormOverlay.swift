import AppKit
import ZenTermCore

final class ToolFloatFormOverlay: ConfigFormOverlay, ModalOverlay {

    private struct Inputs: Equatable {
        let title, icon, command, dir, width, height: String
        let chord: KeyChord?
        let git, persist, toolbar: Int
    }

    private let editingFloat: ToolFloat?
    private let existingIDs: Set<String>
    private let capture: ShortcutCapture
    private let onSubmit: (ToolFloat, @escaping WriteCompletion) -> Void
    private let onDelete: ((@escaping WriteCompletion) -> Void)?
    private let onSaved: () -> Void
    private let onDeleted: () -> Void
    private let page: SettingsEditorPage?
    private let folderValidation = DirectoryValidation()
    private var isCheckingFolder = false
    private var busyShield: NSView?

    private lazy var header = ModalHeader(
        title: editingFloat == nil ? "New Tool Float" : "Edit Tool Float")

    private let titleField = FieldBox(placeholder: "Open GitDash")
    private lazy var iconPicker: IconPickerField = {
        let picker = IconPickerField(selected: editingFloat?.icon ?? IconCatalog.defaultSymbol)
        picker.onChange = { [weak self] _ in self?.refreshValidity() }
        picker.onArrowUp = { [weak self] in self?.moveVertical(-1) }
        picker.onArrowDown = { [weak self] in self?.moveVertical(1) }
        picker.onTab = { [weak self] in self?.moveTab(1) }
        picker.onBacktab = { [weak self] in self?.moveTab(-1) }
        return picker
    }()
    private let chordChip = KeybindChip()
    private let commandField = FieldBox(placeholder: "npm run dev")
    private let widthField = FieldBox(placeholder: "0.85")
    private let heightField = FieldBox(placeholder: "0.85")
    private let gitSegment = SegmentedControl(options: ["Any Folder", "Git Repos Only"], selectedIndex: 0) { _ in }
    private static let persistOptions: [(mode: ToolFloat.Persistence, title: String)] = [
        (.ephemeral, "Fresh Each Time"), (.directory, "Per Directory"), (.window, "Per Window"),
    ]
    private let persistSegment = SegmentedControl(
        options: persistOptions.map(\.title), selectedIndex: 0
    ) { _ in }
    private let toolbarSegment = SegmentedControl(options: ["Shown", "Hidden"], selectedIndex: 0) { _ in }
    private let dirPicker = DirectoryPickerField(placeholder: "Type a path, or Choose")

    private var titleGroup: LabeledField?
    private var iconGroup: LabeledField?
    private var chordGroup: LabeledField?
    private var commandGroup: LabeledField?
    private var dirGroup: LabeledField?
    private var sizeGroup: LabeledField?

    private var capturedChord: KeyChord?

    private let cancelButton = AppButton(title: "Cancel", variant: .secondary)
    private lazy var submitButton = ModalShell.submitButton(title: editingFloat == nil ? "Add Tool Float" : "Save")
    private let deleteButton = AppButton(title: "Delete", variant: .destructive)
    private let errorLabel = FormErrorLabel(maximumLines: 3)
    private var openingInputs: Inputs?

    init(
        editing: ToolFloat?, existingIDs: Set<String>, capturer: KeybindCapturing?,
        onSubmit: @escaping (ToolFloat, @escaping WriteCompletion) -> Void,
        onSaved: @escaping () -> Void, onCancel: @escaping () -> Void, onDismiss: @escaping () -> Void,
        onDelete: ((@escaping WriteCompletion) -> Void)? = nil, onDeleted: @escaping () -> Void,
        page: SettingsEditorPage? = nil
    ) {
        self.editingFloat = editing
        self.existingIDs = existingIDs
        self.capture = ShortcutCapture(capturer: capturer)
        self.onDelete = onDelete
        self.onSaved = onSaved
        self.onDeleted = onDeleted
        self.onSubmit = onSubmit
        self.page = page
        super.init(width: ChromeMetrics.Modal.standard, onCancel: onCancel, onDismiss: onDismiss)
        card.heightAnchor.constraint(lessThanOrEqualToConstant: FormCard.maxHeight).isActive = true
        if let page {
            page.install(fields: buildFields() + [errorLabel], footer: buildFooter())
            titleField.onArrowLeft = { [weak page] in page?.exitToNav() }
            page.back.onArrowLeft = { [weak page] in page?.exitToNav() }
            page.back.onTab = { [weak self] in self?.moveTab(1) }
            page.back.onBacktab = { [weak self] in self?.moveTab(-1) }
        } else {
            embed(buildContent())
        }
        prefill()
        openingInputs = inputs
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func owns(_ chord: KeyChord) -> Bool { chord == Self.submitChord }

    override var hasUnsavedChanges: Bool { inputs != openingInputs }

    private var inputs: Inputs {
        Inputs(
            title: titleField.text, icon: iconPicker.selected, command: commandField.text, dir: dirPicker.text,
            width: widthField.text, height: heightField.text, chord: capturedChord,
            git: gitSegment.selectedIndex, persist: persistSegment.selectedIndex,
            toolbar: toolbarSegment.selectedIndex)
    }

    private var focusWindow: NSWindow? { page?.owner?.window ?? window }

    override func focus(_ view: NSView?) {
        guard let view else { return }
        if view === self, let back = page?.back {
            focusWindow?.makeFirstResponder(back)
        } else {
            focusWindow?.makeFirstResponder(view)
        }
    }

    override func save(
        disabling buttons: [AppButton], errorLabel: FormErrorLabel, onFailure: @escaping () -> Void,
        onSuccess: @escaping () -> Void, write: (@escaping WriteCompletion) -> Void
    ) {
        guard page != nil else {
            return super.save(
                disabling: buttons, errorLabel: errorLabel, onFailure: onFailure, onSuccess: onSuccess, write: write)
        }
        installBusyShield()
        super.save(
            disabling: buttons, errorLabel: errorLabel,
            onFailure: { [weak self] in
                self?.removeBusyShield()
                onFailure()
            },
            onSuccess: { [weak self] in
                self?.removeBusyShield()
                onSuccess()
            }, write: write)
    }

    private func installBusyShield() {
        guard busyShield == nil, let owner = page?.owner else { return }
        let shield = NSView()
        shield.translatesAutoresizingMaskIntoConstraints = false
        owner.addSubview(shield)
        NSLayoutConstraint.activate([
            shield.leadingAnchor.constraint(equalTo: owner.leadingAnchor),
            shield.trailingAnchor.constraint(equalTo: owner.trailingAnchor),
            shield.topAnchor.constraint(equalTo: owner.topAnchor),
            shield.bottomAnchor.constraint(equalTo: owner.bottomAnchor),
        ])
        busyShield = shield
    }

    private func removeBusyShield() {
        busyShield?.removeFromSuperview()
        busyShield = nil
    }

    func focusInitialResponder() {
        if let card = confirm.card { return card.focusInitialResponder() }
        focus(titleField.field)
    }

    func stopForSettings() {
        capture.end()
        folderValidation.cancel()
        isCheckingFolder = false
        removeBusyShield()
    }

    override func animateOut(completion: @escaping () -> Void) {
        guard !isDismissing else { return }
        capture.end()
        super.animateOut(completion: completion)
    }

    private func buildFields() -> [NSView] {
        wireField(titleField)
        titleField.onChange = { [weak self] in self?.refreshValidity() }
        let titleGroup = LabeledField(caption: SectionCaption("Title", required: true), control: titleField)
        self.titleGroup = titleGroup

        let iconGroup = LabeledField(caption: SectionCaption("Icon"), control: iconPicker)
        self.iconGroup = iconGroup

        chordChip.onActivate = { [weak self] in self?.beginCapture() }
        chordChip.onRemove = { [weak self] in self?.clearChord() }
        chordChip.onArrowUp = { [weak self] in self?.moveVertical(-1) }
        chordChip.onArrowDown = { [weak self] in self?.moveVertical(1) }
        chordChip.onTab = { [weak self] in self?.moveTab(1) }
        chordChip.onBacktab = { [weak self] in self?.moveTab(-1) }
        let chordSpacer = NSView()
        chordSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let chordRow = Self.hStack([chordChip, chordSpacer], spacing: 0)
        let chordGroup = LabeledField(caption: SectionCaption("Shortcut", required: true), control: chordRow)
        self.chordGroup = chordGroup

        wireField(commandField)
        commandField.onChange = { [weak self] in self?.refreshValidity() }
        let commandGroup = LabeledField(caption: SectionCaption("Command", required: true), control: commandField)
        self.commandGroup = commandGroup

        wireField(dirPicker.field)
        dirPicker.field.onChange = { [weak self] in self?.folderChanged() }
        dirPicker.onPicked = { [weak self] _ in self?.folderChanged() }
        dirPicker.wireNav(
            onVertical: { [weak self] in self?.moveVertical($0) },
            onTabForward: { [weak self] in self?.moveTab(1) })
        let dirGroup = LabeledField(caption: SectionCaption("Directory"), control: dirPicker)
        self.dirGroup = dirGroup

        for box in [widthField, heightField] { wireField(box) }
        widthField.onChange = { [weak self] in self?.refreshValidity() }
        heightField.onChange = { [weak self] in self?.refreshValidity() }
        widthField.onArrowRight = { [weak self] in self?.focus(self?.heightField.field) }
        heightField.onArrowLeft = { [weak self] in self?.focus(self?.widthField.field) }
        widthField.onTab = { [weak self] in self?.focus(self?.heightField.field) }
        heightField.onTab = { [weak self] in self?.moveTab(1) }
        heightField.onBacktab = { [weak self] in self?.focus(self?.widthField.field) }
        let times = NSTextField(labelWithString: "×")
        times.font = ChromeType.font(.body)
        times.textColor = Theme.current.chrome.ink(.muted)
        times.setContentHuggingPriority(.required, for: .horizontal)
        let sizeSpacer = NSView()
        sizeSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let sizeRow = Self.hStack([widthField, times, heightField, sizeSpacer], spacing: ChromeMetrics.Spacing.s8)
        widthField.widthAnchor.constraint(equalToConstant: ChromeMetrics.ControlWidth.number).isActive = true
        heightField.widthAnchor.constraint(equalTo: widthField.widthAnchor).isActive = true
        let sizeGroup = LabeledField(
            caption: SectionCaption("Size (fraction of tile)"), control: sizeRow)
        self.sizeGroup = sizeGroup

        wireSegment(gitSegment)
        let gitGroup = FormCard.verticalStack(
            [SectionCaption("Open in"), NSStackView.huggingRow(gitSegment)], spacing: ChromeMetrics.Spacing.s6)

        wireSegment(persistSegment)
        let persistGroup = FormCard.verticalStack(
            [SectionCaption("Keep running"), NSStackView.huggingRow(persistSegment)], spacing: ChromeMetrics.Spacing.s6)

        wireSegment(toolbarSegment)
        let toolbarGroup = FormCard.verticalStack(
            [SectionCaption("Toolbar button"), NSStackView.huggingRow(toolbarSegment)],
            spacing: ChromeMetrics.Spacing.s6)

        cancelButton.onTap = { [weak self] in self?.cancelDiscardingChanges() }
        submitButton.onTap = { [weak self] in self?.submit() }
        for button in [cancelButton, submitButton] {
            button.isKeyboardFocusable = true
            button.onArrowUp = { [weak self] in self?.moveVertical(-1) }
            button.onArrowDown = { [weak self] in self?.moveVertical(1) }
            button.onTab = { [weak self] in self?.moveTab(1) }
            button.onBacktab = { [weak self] in self?.moveTab(-1) }
        }
        submitButton.onArrowLeft = { [weak self] in self?.focus(self?.cancelButton) }
        cancelButton.onArrowRight = { [weak self] in self?.focus(self?.submitButton) }
        if onDelete != nil {
            deleteButton.isKeyboardFocusable = true
            deleteButton.onTap = { [weak self] in self?.delete() }
            deleteButton.onArrowUp = { [weak self] in self?.moveVertical(-1) }
            deleteButton.onArrowDown = { [weak self] in self?.moveVertical(1) }
            deleteButton.onTab = { [weak self] in self?.moveTab(1) }
            deleteButton.onBacktab = { [weak self] in self?.moveTab(-1) }
            deleteButton.onArrowRight = { [weak self] in self?.focus(self?.cancelButton) }
            cancelButton.onArrowLeft = { [weak self] in self?.focus(self?.deleteButton) }
        }
        if page != nil {
            submitButton.onTab = { [weak self] in self?.moveTab(1) }
            cancelButton.onBacktab = { [weak self] in self?.moveTab(-1) }
            cancelButton.onTab = { [weak self] in self?.moveTab(1) }
            deleteButton.onBacktab = { [weak self] in self?.moveTab(-1) }
        } else {
            submitButton.onTab = { [weak self] in self?.focus(self?.cancelButton) }
            cancelButton.onBacktab = { [weak self] in self?.focus(self?.submitButton) }
            if onDelete != nil {
                cancelButton.onTab = { [weak self] in self?.focus(self?.deleteButton) }
                deleteButton.onBacktab = { [weak self] in self?.focus(self?.cancelButton) }
            } else {
                cancelButton.onTab = { [weak self] in self?.moveTab(1) }
            }
        }
        return [
            titleGroup, iconGroup, chordGroup, commandGroup, dirGroup, sizeGroup,
            gitGroup, persistGroup, toolbarGroup,
        ]
    }

    private func buildFooter() -> ModalActionBar {
        let actionBar = ModalActionBar(
            leading: onDelete == nil ? [] : [deleteButton], trailing: [cancelButton, submitButton])
        return actionBar
    }

    private func buildContent() -> NSStackView {
        let fields = buildFields()
        return FormCard.content(
            rows: [header] + fields, footer: FormCard.footer(buildFooter(), failure: errorLabel),
            spacing: ChromeMetrics.Spacing.modalSectionGap)
    }

    /// Seeds only a chord capture would accept, or Save writes back a `key:` the load refused.
    private func prefill() {
        chordChip.render(shortcut: "")
        guard let float = editingFloat else { return }
        titleField.setText(float.title)
        let keymap = GeneralConfig.current.keymap
        if ShortcutCapture.refusal(of: float.toggle, ownAction: ownAction, keymap: keymap) == nil {
            capturedChord = float.toggle
            chordChip.render(shortcut: float.toggle.displayGlyph)
        }
        commandField.setText(float.command)
        if float.widthFraction != ToolFloatConfig.defaultFraction {
            widthField.setText(ToolFloatConfig.fractionText(float.widthFraction))
        }
        if float.heightFraction != ToolFloatConfig.defaultFraction {
            heightField.setText(ToolFloatConfig.fractionText(float.heightFraction))
        }
        gitSegment.setSelection(float.requiresGitRepo ? 1 : 0)
        if let dir = float.dir { dirPicker.setText(HomeFolder.abbreviating(dir.path)) }
        if let index = Self.persistOptions.firstIndex(where: { $0.mode == float.persist }) {
            persistSegment.setSelection(index)
        }
        toolbarSegment.setSelection(float.showsInToolbar ? 0 : 1)
    }

    private var ownAction: KeyAction? { editingFloat.map { .toggleFloat($0.id) } }

    private func beginCapture() {
        guard capture.isAvailable else {
            chordGroup?.setMessage(ShortcutCapture.unavailableMessage)
            return
        }
        chordGroup?.setMessage(nil)
        chordChip.setCapturing(true)
        capture.begin(
            over: page?.owner ?? self, near: chordChip, ownAction: ownAction, canTake: false,
            onDismiss: { [weak self] in self?.cancelCapture() },
            onVerdict: { [weak self] verdict in
                guard let self else { return }
                switch verdict {
                case .cancel: self.cancelCapture()
                case .clear:
                    self.endCapture()
                    self.clearChord()
                case .accept(let chord): self.commit(chord)
                case .preview, .refuse, .conflict, .take: break
                }
            })
    }

    private func commit(_ chord: KeyChord) {
        capturedChord = chord
        capture.stopListening()
        chordChip.render(shortcut: chord.displayGlyph)
        capture.acknowledge(chord, note: "Shortcut recorded.") { [weak self] in self?.chordChip.setCapturing(false) }
        refreshValidity()
    }

    private func endCapture() {
        capture.end()
        chordChip.setCapturing(false)
    }

    private func renderChord() { chordChip.render(shortcut: capturedChord?.displayGlyph ?? "") }

    private func clearChord() {
        capturedChord = nil
        renderChord()
        refreshValidity()
    }

    private func cancelCapture() {
        endCapture()
        renderChord()
    }

    var settingsStops: [NSView] { [page?.back].compactMap { $0 } + formStops }

    private var formStops: [NSView] {
        [
            titleField.field, iconPicker, chordChip, commandField.field,
            dirPicker.field.field, widthField.field, gitSegment, persistSegment, toolbarSegment,
        ] + (onDelete == nil ? [] : [deleteButton]) + [cancelButton, submitButton]
    }

    private func verticalStops() -> [NSView] {
        if page != nil { return settingsStops }
        return [
            titleField.field, iconPicker, chordChip, commandField.field,
            dirPicker.field.field, widthField.field, gitSegment, persistSegment, toolbarSegment,
            submitButton,
        ]
    }

    private func moveVertical(_ delta: Int) { move(delta, wrap: false) }

    private func moveTab(_ delta: Int) { move(delta, wrap: true) }

    private func move(_ delta: Int, wrap: Bool) {
        let stops = verticalStops()
        let anchor = currentVerticalAnchor(in: stops).flatMap { anchor in stops.firstIndex { $0 === anchor } }
        SettingsDetail.moveFocus(stops: stops, from: anchor, delta: delta, wrap: wrap) {
            FormCard.revealTarget(for: $0)
        }
    }

    private func currentVerticalAnchor(in stops: [NSView]) -> NSView? {
        if let direct = stops.first(where: isFocused) { return direct }
        if isFocused(heightField.field) { return widthField.field }
        if isFocused(dirPicker.chooseButton) { return dirPicker.field.field }
        if isFocused(cancelButton) || isFocused(deleteButton) { return submitButton }
        return nil
    }

    private func isFocused(_ view: NSView) -> Bool { KeyboardFocus.isFocused(view, in: focusWindow) }

    /// Height is not wired here: it isn't a vertical stop, so `moveVertical` would skip it.
    private func wireField(_ box: FieldBox) {
        box.onArrowUp = { [weak self] in self?.moveVertical(-1) }
        box.onArrowDown = { [weak self] in self?.moveVertical(1) }
        box.onTab = { [weak self] in self?.moveTab(1) }
        box.onBacktab = { [weak self] in self?.moveTab(-1) }
        box.onSubmit = { [weak self] in self?.submit() }
    }

    private func wireSegment(_ segment: SegmentedControl) {
        segment.onChange = { [weak self] _ in self?.errorLabel.clear() }
        segment.onArrowUp = { [weak self] in self?.moveVertical(-1) }
        segment.onArrowDown = { [weak self] in self?.moveVertical(1) }
        segment.onTab = { [weak self] in self?.moveTab(1) }
        segment.onBacktab = { [weak self] in self?.moveTab(-1) }
    }

    private func submit() {
        guard !isCheckingFolder, !isBusy, !isDismissing, !isTearingDown, !confirm.isShowing else { return }
        errorLabel.clear()
        let validation = validate(submitting: true)
        guard validation.isValid else { return validation.revealFirstInvalid() }
        let text = dirPicker.text
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return submitValidatedFloat(dir: nil) }
        isCheckingFolder = true
        folderValidation.check {
            ToolFloatConfig.resolveDir(text)
        } completion: { [weak self] folder, exists in
            guard let self, !self.isDismissing, !self.isTearingDown else { return }
            self.isCheckingFolder = false
            let validation = self.validate(submitting: true, folderExists: exists)
            guard validation.isValid else { return validation.revealFirstInvalid() }
            self.submitValidatedFloat(dir: folder)
        }
    }

    private func folderChanged() {
        folderValidation.cancel()
        isCheckingFolder = false
        refreshValidity()
    }

    private func submitValidatedFloat(dir: URL?) {
        guard let float = buildFloat(dir: dir) else { return }
        endCapture()
        save(
            disabling: [submitButton, deleteButton, cancelButton], errorLabel: errorLabel,
            onFailure: { [weak self] in
                self?.focusInitialResponder()
                self?.errorLabel.scrollToVisible(self?.errorLabel.bounds ?? .zero)
            }, onSuccess: onSaved,
            write: { onSubmit(float, $0) })
    }

    private func delete() {
        guard !isBusy, !isDismissing, let editingFloat else { return }
        folderValidation.cancel()
        isCheckingFolder = false
        endCapture()
        errorLabel.clear()
        if let owner = page?.owner {
            owner.ask(Self.deletePrompt(named: editingFloat.title)) { [weak self] accepted in
                guard accepted else { return }
                self?.performDelete()
            }
            return
        }
        guard confirm.card == nil else { return }
        folderValidation.cancel()
        isCheckingFolder = false
        endCapture()
        errorLabel.clear()
        let name = editingFloat.title
        confirm.present(
            ConfirmCard(
                Self.deletePrompt(named: name),
                onCancel: { [weak self] in self?.confirm.dismiss { self?.focus(self?.deleteButton) } },
                onConfirm: { [weak self] in self?.confirm.dismiss { self?.performDelete() } }))
    }

    static func deletePrompt(named name: String) -> ConfirmPrompt {
        ConfirmPrompt(
            title: "Delete \(name)", body: .message("Deleting \(name) removes its command and shortcut."),
            confirmLabel: "Delete")
    }

    private func performDelete() {
        guard let onDelete else { return }
        save(
            disabling: [submitButton, deleteButton, cancelButton], errorLabel: errorLabel,
            onFailure: { [weak self] in
                self?.focus(self?.deleteButton)
                self?.errorLabel.scrollToVisible(self?.errorLabel.bounds ?? .zero)
            }, onSuccess: onDeleted, write: onDelete)
    }

    private func buildFloat(dir: URL?) -> ToolFloat? {
        let title = titleField.text.trimmingCharacters(in: .whitespaces)
        let command = commandField.text.trimmingCharacters(in: .whitespaces)
        let id = ToolFloatConfig.slug(forTitle: title)
        guard !id.isEmpty, !command.isEmpty, let chord = capturedChord else { return nil }
        return ToolFloat(
            id: id,
            order: editingFloat?.order ?? Self.nextOrder(),
            title: title,
            icon: iconPicker.selected,
            command: command,
            dir: dir,
            widthFraction: fraction(widthField),
            heightFraction: fraction(heightField),
            requiresGitRepo: gitSegment.selectedIndex == 1,
            persist: Self.persistOptions[persistSegment.selectedIndex].mode,
            toggle: chord,
            showsInToolbar: toolbarSegment.selectedIndex == 0)
    }

    private static func nextOrder() -> Int {
        (GeneralConfig.current.floats.map(\.order).max() ?? 0) + 1
    }

    /// The float grammar has no quote escape, so a `"` can't round-trip.
    @discardableResult
    private func validate(submitting: Bool, folderExists: Bool? = nil) -> FormValidation {
        var validation = FormValidation()

        let title = titleField.text.trimmingCharacters(in: .whitespaces)
        var titleMessage: String?
        if title.contains("\"") {
            titleMessage = "Can't contain a \" character."
        } else if !title.isEmpty, ToolFloatConfig.slug(forTitle: title).isEmpty {
            titleMessage = "Needs at least one letter or number."
        } else if !title.isEmpty, existingIDs.contains(ToolFloatConfig.slug(forTitle: title)) {
            titleMessage = "A tool float with this title already exists."
        } else if submitting, title.isEmpty {
            titleMessage = "Enter a title."
        }
        validation.flag(titleGroup, titleMessage, at: titleField.field)

        validation.flag(
            chordGroup, submitting && capturedChord == nil ? "Set a shortcut (needs ⌘ ⇧ ⌥ or ⌃)." : nil,
            at: chordChip)

        let command = commandField.text.trimmingCharacters(in: .whitespaces)
        var commandMessage: String?
        if command.contains("\"") {
            commandMessage = "Can't contain a \" character."
        } else if submitting, command.isEmpty {
            commandMessage = "Enter a command."
        }
        validation.flag(commandGroup, commandMessage, at: commandField.field)

        let dirText = dirPicker.text.trimmingCharacters(in: .whitespaces)
        var dirMessage: String?
        if dirText.contains("\"") {
            dirMessage = "Can't contain a \" character."
        } else if folderExists == false {
            dirMessage = "That folder doesn't exist."
        }
        validation.flag(dirGroup, dirMessage, at: dirPicker.field.field)

        let sizeField = firstInvalidSizeField()
        validation.flag(
            sizeGroup, sizeField == nil ? nil : "Enter a number from 0.2 to 1.0.", at: sizeField ?? widthField.field)

        return validation
    }

    private func firstInvalidSizeField() -> NSView? {
        for box in [widthField, heightField] {
            let text = box.text.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            guard let value = Double(text), ToolFloatConfig.fractionRange.contains(CGFloat(value)) else {
                return box.field
            }
        }
        return nil
    }

    private func refreshValidity() {
        errorLabel.clear()
        validate(submitting: false)
    }

    private func fraction(_ box: FieldBox) -> CGFloat {
        let text = box.text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, let value = Double(text) else { return ToolFloatConfig.defaultFraction }
        return ToolFloatConfig.clampedFraction(value)
    }

    private static func hStack(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = spacing
        return stack
    }
}
