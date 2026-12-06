import AppKit

final class ToolFloatFormOverlay: ModalShell, ModalOverlay {
    static let width: CGFloat = 460

    private struct Inputs: Equatable {
        let title, icon, command, dir, width, height: String
        let chord: Chord?
        let git, persist, toolbar: Int
    }

    private let editingFloat: ToolFloat?
    private let existingIDs: Set<String>
    private let capturer: KeybindCapturing?
    private let onSubmit: (ToolFloat) -> String?
    private let onDelete: (() -> String?)?

    private lazy var header = ModalHeader(
        title: editingFloat == nil ? "New Tool Float" : "Edit Tool Float", chip: .tool)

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

    private var capturedChord: Chord?
    private let hint = KeybindHintHost()
    private var captureCloseTimer: DispatchWorkItem?

    private let cancelButton = AppButton(title: "Cancel", variant: .secondary)
    private lazy var submitButton = ModalShell.submitButton(title: editingFloat == nil ? "Add Tool Float" : "Save")
    private let deleteButton = AppButton(title: "Delete", variant: .destructive)
    private let errorLabel = FormErrorLabel(maximumLines: 3)
    private var openingInputs: Inputs?

    init(
        editing: ToolFloat?, existingIDs: Set<String>, capturer: KeybindCapturing?,
        onSubmit: @escaping (ToolFloat) -> String?, onCancel: @escaping () -> Void,
        onDismiss: @escaping () -> Void, onDelete: (() -> String?)? = nil
    ) {
        self.editingFloat = editing
        self.existingIDs = existingIDs
        self.capturer = capturer
        self.onDelete = onDelete
        self.onSubmit = onSubmit
        super.init(width: Self.width, onCancel: onCancel, onDismiss: onDismiss)
        card.heightAnchor.constraint(lessThanOrEqualToConstant: FormCard.maxHeight).isActive = true
        embed(buildContent())
        prefill()
        openingInputs = inputs
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func owns(_ chord: Chord) -> Bool { chord == Self.submitChord }

    override var hasUnsavedChanges: Bool { inputs != openingInputs }

    private var inputs: Inputs {
        Inputs(
            title: titleField.text, icon: iconPicker.selected, command: commandField.text, dir: dirPicker.text,
            width: widthField.text, height: heightField.text, chord: capturedChord,
            git: gitSegment.selectedIndex, persist: persistSegment.selectedIndex,
            toolbar: toolbarSegment.selectedIndex)
    }

    func focusInitialResponder() {
        if let card = confirm.card { return card.focusInitialResponder() }
        window?.makeFirstResponder(titleField.field)
    }

    override func animateOut(completion: @escaping () -> Void) {
        guard !isDismissing else { return }
        captureCloseTimer?.cancel()
        capturer?.endCapture()
        hideHint()
        super.animateOut(completion: completion)
    }

    private func buildContent() -> NSStackView {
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
        dirPicker.field.onChange = { [weak self] in self?.refreshValidity() }
        dirPicker.onPicked = { [weak self] _ in self?.refreshValidity() }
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
        widthField.widthAnchor.constraint(equalToConstant: 72).isActive = true
        heightField.widthAnchor.constraint(equalTo: widthField.widthAnchor).isActive = true
        let sizeGroup = LabeledField(
            caption: SectionCaption("Size (fraction of tile)"), control: sizeRow)
        self.sizeGroup = sizeGroup

        wireSegment(gitSegment)
        let gitGroup = Self.vStack(
            [SectionCaption("Open in"), NSStackView.huggingRow(gitSegment)], spacing: ChromeMetrics.Spacing.s6)

        wireSegment(persistSegment)
        let persistGroup = Self.vStack(
            [SectionCaption("Keep running"), NSStackView.huggingRow(persistSegment)], spacing: ChromeMetrics.Spacing.s6)

        wireSegment(toolbarSegment)
        let toolbarGroup = Self.vStack(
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
        submitButton.onTab = { [weak self] in self?.focus(self?.cancelButton) }
        cancelButton.onBacktab = { [weak self] in self?.focus(self?.submitButton) }
        if onDelete != nil {
            cancelButton.onTab = { [weak self] in self?.focus(self?.deleteButton) }
            deleteButton.onBacktab = { [weak self] in self?.focus(self?.cancelButton) }
        } else {
            cancelButton.onTab = { [weak self] in self?.moveTab(1) }
        }
        let actionBar = ModalActionBar(
            leading: onDelete == nil ? [] : [deleteButton], trailing: [cancelButton, submitButton])
        let footer = FormCard.footer(actionBar, failure: errorLabel)

        return FormCard.content(
            rows: [
                header, titleGroup, iconGroup, chordGroup, commandGroup, dirGroup, sizeGroup,
                gitGroup, persistGroup, toolbarGroup,
            ], footer: footer, spacing: ChromeMetrics.Spacing.modalSectionGap)
    }

    /// Seeds only a chord capture would accept, or Save writes back a `key:` the load refused.
    private func prefill() {
        chordChip.render(shortcut: "")
        guard let float = editingFloat else { return }
        titleField.setText(float.title)
        if MenuShortcuts.owner(of: float.toggle) == nil, chordConflict(float.toggle) == nil {
            capturedChord = float.toggle
            chordChip.render(shortcut: float.toggle.displayGlyph)
        }
        commandField.setText(float.command)
        if float.widthFraction != ToolFloatParser.defaultFraction {
            widthField.setText(ToolFloatParser.fractionText(float.widthFraction))
        }
        if float.heightFraction != ToolFloatParser.defaultFraction {
            heightField.setText(ToolFloatParser.fractionText(float.heightFraction))
        }
        gitSegment.setSelection(float.requiresGitRepo ? 1 : 0)
        if let dir = float.dir { dirPicker.setText(PathDisplay.abbreviatingHome(dir.path)) }
        if let index = Self.persistOptions.firstIndex(where: { $0.mode == float.persist }) {
            persistSegment.setSelection(index)
        }
        toolbarSegment.setSelection(float.showsInToolbar ? 0 : 1)
    }

    private func beginCapture() {
        guard let capturer else {
            chordGroup?.setMessage("Shortcut capture is unavailable.")
            return
        }
        chordGroup?.setMessage(nil)
        chordChip.setCapturing(true)
        showHint()
        capturer.beginCapture { [weak self] event in self?.handleCaptureEvent(event) }
    }

    /// Refuses menu chords itself: the live keymap `chordConflict` asks never contains them.
    private func handleCaptureEvent(_ event: NSEvent) {
        if event.type == .flagsChanged {
            hint.bubble?.setPreview(Chord.modifierGlyph(event.modifierFlags))
            return
        }
        switch KeyboardFocus.key(for: event) {
        case .escape:
            endCapture()
            renderChord()
            return
        case .delete:
            endCapture()
            clearChord()
            return
        default: break
        }
        guard let chord = Chord(event: event) else { return }
        hint.bubble?.setPreview(chord.displayGlyph)
        hint.bubble?.clearError()
        guard chord.command || chord.shift || chord.option || chord.control else {
            hint.bubble?.showError("Add at least one modifier (⌘ ⇧ ⌥ ⌃).")
            return
        }
        if let menuItem = MenuShortcuts.owner(of: chord) {
            hint.bubble?.showError("\(chord.displayGlyph) is the \(menuItem) menu shortcut.")
            return
        }
        if let conflict = chordConflict(chord) {
            hint.bubble?.showError(conflict)
            return
        }
        commit(chord)
    }

    private func chordConflict(_ chord: Chord) -> String? {
        let ownAction: KeyInterceptor.ReservedChord? = editingFloat.map { .toggleToolFloat($0.id) }
        guard let owner = GeneralConfig.current.keymap[chord], owner != ownAction else { return nil }
        return "That shortcut is already in use."
    }

    private func commit(_ chord: Chord) {
        capturedChord = chord
        capturer?.endCapture()
        chordChip.render(shortcut: chord.displayGlyph)
        hint.bubble?.setPreview(chord.displayGlyph)
        hint.bubble?.showSuccess("Shortcut saved.")
        let close = DispatchWorkItem { [weak self] in
            self?.hideHint()
            self?.chordChip.setCapturing(false)
        }
        captureCloseTimer = close
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.Linger.ack, execute: close)
        refreshValidity()
    }

    private func endCapture() {
        captureCloseTimer?.cancel()
        capturer?.endCapture()
        hideHint()
        chordChip.setCapturing(false)
    }

    private func renderChord() { chordChip.render(shortcut: capturedChord?.displayGlyph ?? "") }

    private func clearChord() {
        capturedChord = nil
        renderChord()
        refreshValidity()
    }

    private func showHint() {
        hint.show(over: self, near: chordChip) { [weak self] in self?.cancelCapture() }
    }

    private func cancelCapture() {
        endCapture()
        renderChord()
    }

    private func hideHint() { hint.hide() }

    private func verticalStops() -> [NSView] {
        [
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

    private func isFocused(_ view: NSView) -> Bool { KeyboardFocus.isFocused(view, in: window) }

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
        guard !isDismissing, !confirm.isShowing else { return }
        errorLabel.clear()
        let validation = validate(submitting: true)
        guard validation.isValid else { return validation.revealFirstInvalid() }
        guard let float = buildFloat() else { return }
        if let failure = onSubmit(float) {
            showFailure(failure)
            focusInitialResponder()
        }
    }

    private func delete() {
        guard !isDismissing, let editingFloat, confirm.card == nil else { return }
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
        if let failure = onDelete?() {
            showFailure(failure)
            focus(deleteButton)
        }
    }

    private func showFailure(_ message: String) { errorLabel.show(message) }

    private func buildFloat() -> ToolFloat? {
        let title = titleField.text.trimmingCharacters(in: .whitespaces)
        let command = commandField.text.trimmingCharacters(in: .whitespaces)
        let id = ToolFloatParser.slug(forTitle: title)
        guard !id.isEmpty, !command.isEmpty, let chord = capturedChord else { return nil }
        let pinnedDir = dirPicker.text.trimmingCharacters(in: .whitespaces)
        return ToolFloat(
            id: id,
            order: editingFloat?.order ?? Self.nextOrder(),
            title: title,
            icon: iconPicker.selected,
            command: command,
            dir: ToolFloatParser.resolveDir(pinnedDir),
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
    private func validate(submitting: Bool) -> FormValidation {
        var validation = FormValidation()

        let title = titleField.text.trimmingCharacters(in: .whitespaces)
        var titleMessage: String?
        if title.contains("\"") {
            titleMessage = "Can't contain a \" character."
        } else if !title.isEmpty, ToolFloatParser.slug(forTitle: title).isEmpty {
            titleMessage = "Needs at least one letter or number."
        } else if !title.isEmpty, existingIDs.contains(ToolFloatParser.slug(forTitle: title)) {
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
        } else if submitting, let dirURL = ToolFloatParser.resolveDir(dirText),
            !PathDisplay.isDirectory(dirURL)
        {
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
            guard let value = Double(text), ToolFloatParser.fractionRange.contains(CGFloat(value)) else {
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
        guard !text.isEmpty, let value = Double(text) else { return ToolFloatParser.defaultFraction }
        return ToolFloatParser.clampedFraction(value)
    }

    private static func hStack(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = spacing
        return stack
    }

    private static func vStack(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.setHuggingPriority(.defaultLow, for: .horizontal)
        for view in views { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        return stack
    }
}
