import AppKit
import LayoutKit
import WorktreeKit
import ZenTermCore

final class WorkspaceFormOverlay: ConfigFormOverlay, ModalOverlay {
    // Taller than `FormCard.maxHeight` so the tab drawing and a few env rows fit before the body scrolls.
    static let maxHeight: CGFloat = 580
    private static let nameWidth: CGFloat = 210
    private static let namePlaceholder = "Named after the folder"
    static let launchFocusChord = KeyChord(command: true, key: "l")

    private struct Inputs: Equatable {
        let title, folder: String
        let env: [[String]]
        let carry: Set<String>
        let tabs: [Workspace.Tab]
        let launchFocus: Workspace.LaunchFocus
    }

    private enum FocusSpot {
        case chip
        case region(Workspace.Region)
        case elsewhere
    }

    private let editingWorkspace: Workspace?
    private let existingTitles: Set<String>
    private let onSubmit: (Workspace, @escaping WriteCompletion) -> Void
    private let onSaved: (Workspace) -> Void
    private let onDelete: ((@escaping WriteCompletion) -> Void)?
    private let onDeleteConfirmation: ((ConfirmPrompt, @escaping (Bool) -> Void) -> Void)?
    private let onDeleted: () -> Void
    private let page: SettingsEditorPage?
    private weak var mountedWindow: NSWindow?
    private let folderValidation = DirectoryValidation()
    private var folderExists: Bool?
    private var isCheckingFolder = false
    private var form: WorkspaceForm

    private lazy var header = ModalHeader(
        title: editingWorkspace == nil ? "Add Workspace" : "Edit Workspace")

    private let titleField = FieldBox(placeholder: WorkspaceFormOverlay.namePlaceholder)
    private let folderPicker = DirectoryPickerField(placeholder: "Type a path, or Choose")
    private var titleGroup: LabeledField?
    private var folderGroup: LabeledField?

    private let tabStrip = WorkspaceTabStrip()
    private let drawing = WorkspaceTabDrawing()
    private var tabsGroup: LabeledField?

    private var envRows: [EnvRow] = []
    private let envStack = NSStackView()
    private let envError = FormErrorLabel()
    private let addVarButton = AppButton(title: "＋ Add Variable", variant: .muted)
    private let carryPicker = CarryPicker()
    private let notice = NSTextField(labelWithString: "")
    private let undoButton = AppButton(title: "Undo", variant: .secondary)
    private let cancelButton = AppButton(title: "Cancel", variant: .secondary)
    private lazy var addButton = ModalShell.submitButton(title: editingWorkspace == nil ? "Add Workspace" : "Save")
    private let errorLabel = FormErrorLabel(maximumLines: 3)
    private let deleteButton = AppButton(title: "Delete", variant: .destructive)
    private var openingInputs: Inputs?

    init(
        editing: Workspace? = nil, existingTitles: Set<String>,
        onSubmit: @escaping (Workspace, @escaping WriteCompletion) -> Void,
        onSaved: @escaping (Workspace) -> Void, onCancel: @escaping () -> Void,
        onDismiss: @escaping () -> Void, onDelete: ((@escaping WriteCompletion) -> Void)? = nil,
        onDeleted: @escaping () -> Void,
        onDeleteConfirmation: ((ConfirmPrompt, @escaping (Bool) -> Void) -> Void)? = nil,
        page: SettingsEditorPage? = nil
    ) {
        self.editingWorkspace = editing
        self.existingTitles = existingTitles
        self.onSubmit = onSubmit
        self.onDelete = onDelete
        self.onDeleteConfirmation = onDeleteConfirmation
        self.onSaved = onSaved
        self.onDeleted = onDeleted
        self.page = page
        self.form = WorkspaceForm(editing: editing)
        super.init(width: ChromeMetrics.Modal.wide, onCancel: onCancel, onDismiss: onDismiss)
        if let page {
            configurePage(page)
        } else {
            card.heightAnchor.constraint(lessThanOrEqualToConstant: Self.maxHeight).isActive = true
            embed(buildContent())
        }
        prefill()
        renderTabs()
        folderChanged()
        openingInputs = inputs
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var hasUnsavedChanges: Bool { inputs != openingInputs }

    private var inputs: Inputs {
        Inputs(
            title: titleField.text, folder: folderPicker.text, env: envRows.map { [$0.key, $0.value] },
            carry: Set(carryPicker.carried), tabs: form.tabs, launchFocus: form.launchFocus)
    }

    var firstFocusStop: NSView { titleField.field }

    func install(in window: NSWindow?) { mountedWindow = window }

    private var focusWindow: NSWindow? { mountedWindow ?? window }

    override func focus(_ view: NSView?) {
        guard let view else { return }
        focusWindow?.makeFirstResponder(view)
    }

    func focusInitialResponder() {
        if let card = confirm.card { return card.focusInitialResponder() }
        focusWindow?.makeFirstResponder(titleField.field)
    }

    override func cancel() {
        if !tabStrip.cancelRename() { super.cancel() }
    }

    override func dismiss() {
        tabStrip.commitRename()
        super.dismiss()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if !isBusy, !confirm.isShowing, KeyChord(event: event) == Self.launchFocusChord {
            return drawing.openFocusedAtFocusedRegion()
        }
        return super.performKeyEquivalent(with: event)
    }

    func owns(_ chord: KeyChord) -> Bool { chord == Self.submitChord || chord == Self.launchFocusChord }

    func cancelActiveStep() -> Bool { tabStrip.cancelRename() }

    func handle(_ chord: KeyAction) -> Bool {
        guard !isBusy else { return true }
        if chord != .command(.renameTab) { tabStrip.commitRename() }
        switch chord {
        case .command(.newTab): addTab()
        case .command(.closeTab): removeTab(at: form.selected, focusingStrip: isStripFocused)
        case .command(.moveTabLeft): moveSelectedTab(by: -1)
        case .command(.moveTabRight): moveSelectedTab(by: 1)
        case .command(.prevTab): selectTab(cycling: -1)
        case .command(.nextTab): selectTab(cycling: 1)
        case .selectTab(let n): selectTab(Int(n) - 1)
        case .command(.renameTab): tabStrip.beginRenamingSelected()
        default: return false
        }
        return true
    }

    /// Recolors in place rather than rebuilding, which would lose uncommitted typed values.
    override func reapplyTheme() {
        super.reapplyTheme()
        notice.textColor = Theme.current.chrome.ink(.subtle)
    }

    private func configurePage(_ page: SettingsEditorPage) {
        let nameRow = buildNameRow()
        titleField.onArrowLeft = { [weak self] in self?.page?.exitToNav() }
        titleField.onBacktab = { [weak self] in self?.focus(self?.page?.back) }
        let tabsGroup = buildTabsGroup()

        envStack.orientation = .vertical
        envStack.alignment = .leading
        envStack.spacing = ChromeMetrics.Spacing.s6
        addVarButton.onTap = { [weak self] in self?.addEnvRow() }
        let envControls = FormCard.verticalStack(
            [envStack, Self.leadingWrap(addVarButton), envError], spacing: ChromeMetrics.Spacing.s8)
        let envGroup = FormCard.verticalStack(
            [SectionCaption("Environment"), envControls], spacing: ChromeMetrics.Spacing.s6)

        carryPicker.onChanged = { [weak self] in self?.refreshValidity() }
        carryPicker.onArrowUp = { [weak self] in self?.moveVertical(-1) }
        carryPicker.onArrowDown = { [weak self] in self?.moveVertical(1) }
        carryPicker.onTab = { [weak self] in self?.moveTab(1) }
        carryPicker.onBacktab = { [weak self] in self?.moveTab(-1) }
        carryPicker.onFocusLost = { [weak self] in self?.focus(self?.addVarButton) }
        let carryGroup = FormCard.verticalStack(
            [SectionCaption("Copy into new worktrees"), carryPicker], spacing: ChromeMetrics.Spacing.s6)
        configureFooter()
        let noticeRow = NSStackView(views: [notice, undoButton])
        noticeRow.orientation = .horizontal
        noticeRow.alignment = .centerY
        noticeRow.spacing = ChromeMetrics.Spacing.s8
        deleteButton.isHidden = onDelete == nil
        let actionRow = NSStackView(views: [deleteButton, NSView(), cancelButton, addButton])
        actionRow.orientation = .horizontal
        actionRow.alignment = .centerY
        actionRow.spacing = ChromeMetrics.Spacing.s8
        actionRow.setCustomSpacing(ChromeMetrics.Spacing.s16, after: actionRow.arrangedSubviews[1])
        actionRow.arrangedSubviews[1].setContentHuggingPriority(.defaultLow, for: .horizontal)
        let pageFooter = NSStackView(views: [noticeRow, actionRow])
        pageFooter.orientation = .vertical
        pageFooter.alignment = .leading
        pageFooter.spacing = ChromeMetrics.Spacing.s6
        pageFooter.setHuggingPriority(.defaultLow, for: .horizontal)
        noticeRow.widthAnchor.constraint(equalTo: pageFooter.widthAnchor).isActive = true
        actionRow.widthAnchor.constraint(equalTo: pageFooter.widthAnchor).isActive = true
        page.install(
            fields: [nameRow, tabsGroup, envGroup, carryGroup, errorLabel],
            footerView: FormCard.insetRow(pageFooter), footer: nil)
        page.back.onArrowLeft = { [weak page] in page?.exitToNav() }
        page.back.onArrowRight = { [weak self] in self?.focus(self?.titleField.field) }
        page.back.onArrowDown = { [weak self] in self?.focus(self?.titleField.field) }
        page.back.onTab = { [weak self] in self?.focus(self?.titleField.field) }
        page.back.onBacktab = { [weak page] in page?.exitToNav() }
    }

    private var actionsBar: ModalActionBar {
        var leading: [NSView] = []
        if onDelete != nil { leading.append(deleteButton) }
        return ModalActionBar(leading: leading, trailing: [cancelButton, addButton])
    }

    private func buildContent() -> NSStackView {
        let nameRow = buildNameRow()
        let tabsGroup = buildTabsGroup()

        envStack.orientation = .vertical
        envStack.alignment = .leading
        envStack.spacing = ChromeMetrics.Spacing.s6
        addVarButton.onTap = { [weak self] in self?.addEnvRow() }
        let envControls = FormCard.verticalStack(
            [envStack, Self.leadingWrap(addVarButton), envError], spacing: ChromeMetrics.Spacing.s8)
        let envGroup = FormCard.verticalStack(
            [SectionCaption("Environment"), envControls], spacing: ChromeMetrics.Spacing.s6)

        carryPicker.onChanged = { [weak self] in self?.refreshValidity() }
        carryPicker.onArrowUp = { [weak self] in self?.moveVertical(-1) }
        carryPicker.onArrowDown = { [weak self] in self?.moveVertical(1) }
        carryPicker.onTab = { [weak self] in self?.moveTab(1) }
        carryPicker.onBacktab = { [weak self] in self?.moveTab(-1) }
        carryPicker.onFocusLost = { [weak self] in self?.focus(self?.addVarButton) }
        let carryGroup = FormCard.verticalStack(
            [SectionCaption("Copy into new worktrees"), carryPicker], spacing: ChromeMetrics.Spacing.s6)

        return FormCard.content(
            rows: [header, nameRow, tabsGroup, envGroup, carryGroup], footer: buildFooter(),
            spacing: ChromeMetrics.Spacing.modalSectionGap)
    }

    private func buildNameRow() -> NSView {
        wireField(titleField)
        titleField.onChange = { [weak self] in self?.nameEdited() }
        titleField.onArrowRight = { [weak self] in self?.focus(self?.folderPicker.field.field) }
        let titleGroup = LabeledField(caption: SectionCaption("Workspace name", required: true), control: titleField)
        if page == nil { titleGroup.widthAnchor.constraint(equalToConstant: Self.nameWidth).isActive = true }
        self.titleGroup = titleGroup

        wireField(folderPicker.field)
        folderPicker.onPicked = { [weak self] _ in self?.folderChanged() }
        folderPicker.field.onChange = { [weak self] in self?.folderChanged() }
        folderPicker.wireNav(
            onVertical: { [weak self] in self?.moveVertical($0) },
            onTabForward: { [weak self] in self?.moveTab(1) })
        folderPicker.field.onArrowLeft = { [weak self] in self?.focus(self?.titleField.field) }
        let folderGroup = LabeledField(caption: SectionCaption("Folder", required: true), control: folderPicker)
        folderGroup.setContentHuggingPriority(.defaultLow, for: .horizontal)
        self.folderGroup = folderGroup

        let row = NSStackView(views: [titleGroup, folderGroup])
        row.orientation = page == nil ? .horizontal : .vertical
        row.alignment = page == nil ? .top : .leading
        if page != nil { titleGroup.widthAnchor.constraint(equalTo: row.widthAnchor).isActive = true }
        row.distribution = .fill
        row.spacing = page == nil ? ChromeMetrics.Spacing.s12 : ChromeMetrics.Spacing.modalSectionGap
        if page != nil { folderGroup.widthAnchor.constraint(equalTo: row.widthAnchor).isActive = true }
        return row
    }

    private func buildTabsGroup() -> NSView {
        tabStrip.onSelect = { [weak self] index in self?.selectTab(index) }
        tabStrip.onAdd = { [weak self] in self?.addTab() }
        tabStrip.onRemove = { [weak self] index in self?.removeTab(at: index, focusingStrip: true) }
        tabStrip.onRename = { [weak self] index, name in
            self?.form.renameTab(at: index, to: name)
            self?.tabsChanged()
        }
        tabStrip.onMove = { [weak self] from, to in
            self?.form.moveTab(at: from, to: to)
            self?.tabsChanged()
        }
        tabStrip.onArrowUp = { [weak self] in self?.drawing.focus(.bottom) }
        tabStrip.onArrowDown = { [weak self] in self?.moveVertical(1) }
        tabStrip.onTab = { [weak self] in self?.moveTab(1) }
        tabStrip.onBacktab = { [weak self] in self?.moveTab(-1) }

        drawing.onCommandChanged = { [weak self] region, text in
            guard let self else { return }
            self.form.setCommand(text, in: region, ofTab: self.form.selected)
            self.renderTabs()
            self.refreshValidity()
        }
        drawing.onDrawerClosed = { [weak self] _ in
            guard let self else { return }
            if let message = self.form.repairLaunchFocus() { self.showNotice(message, undoable: false) }
            self.renderTabs()
        }
        drawing.onOpenFocused = { [weak self] region in
            guard let self, self.form.setLaunchFocus(region, inTab: self.form.selected) else { return }
            if self.form.lastRemoval == nil { self.showNotice(nil, undoable: false) }
            self.renderTabs()
        }
        drawing.onExitUp = { [weak self] in self?.moveVertical(-1) }
        drawing.onExitDown = { [weak self] in self?.moveVertical(1) }
        drawing.onTab = { [weak self] in self?.moveTab(1) }
        drawing.onBacktab = { [weak self] in self?.moveTab(-1) }

        let stack = FormCard.verticalStack([drawing, tabStrip], spacing: ChromeMetrics.Spacing.s10)
        let group = LabeledField(caption: SectionCaption("Tabs"), control: stack)
        tabsGroup = group
        return group
    }

    private func buildFooter() -> NSView {
        configureFooter()
        return FormCard.footer(makeFooterActionBar(), failure: errorLabel)
    }

    private func configureFooter() {
        notice.font = ChromeType.font(.small)
        notice.textColor = Theme.current.chrome.ink(.subtle)
        notice.lineBreakMode = .byTruncatingTail
        notice.maximumNumberOfLines = 1
        notice.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        notice.isHidden = true
        undoButton.isHidden = true
        undoButton.onTap = { [weak self] in self?.undoRemoval() }

        cancelButton.onTap = { [weak self] in self?.closeForm() }
        addButton.onTap = { [weak self] in self?.submit() }
        if onDelete != nil {
            deleteButton.onTap = { [weak self] in self?.delete() }
        }
        for button in [addVarButton, undoButton, cancelButton, addButton, deleteButton] {
            button.isKeyboardFocusable = true
            button.onArrowUp = { [weak self] in self?.moveVertical(-1) }
            button.onArrowDown = { [weak self] in self?.moveVertical(1) }
            button.onTab = { [weak self] in self?.moveTab(1) }
            button.onBacktab = { [weak self] in self?.moveTab(-1) }
        }
        wireFooterArrows()
    }

    private func makeFooterActionBar() -> ModalActionBar {
        var leading: [NSView] = [notice, undoButton]
        if onDelete != nil { leading.insert(deleteButton, at: 0) }
        return ModalActionBar(leading: leading, trailing: [cancelButton, addButton])
    }

    private func wireFooterArrows() {
        var chain: [AppButton] = []
        if onDelete != nil { chain.append(deleteButton) }
        if !undoButton.isHidden { chain.append(undoButton) }
        chain += [cancelButton, addButton]
        for (index, button) in chain.enumerated() {
            let previous = index > 0 ? chain[index - 1] : nil
            let next = index + 1 < chain.count ? chain[index + 1] : nil
            button.onArrowLeft = previous.map { target in { [weak self] in self?.focus(target) } }
            button.onArrowRight = next.map { target in { [weak self] in self?.focus(target) } }
        }
    }

    private func renderTabs() {
        tabStrip.render(form)
        let focus = form.launchFocus
        drawing.render(
            tab: form.selectedTab, index: form.selected, opensFocusedIn: focus.tab == form.selected ? focus.region : nil
        )
    }

    private func tabsChanged() {
        showNotice(nil, undoable: false)
        renderTabs()
        refreshValidity()
    }

    private func showNotice(_ text: String?, undoable: Bool) {
        notice.stringValue = text ?? ""
        notice.isHidden = text == nil
        let showsUndo = text != nil && undoable && form.lastRemoval != nil
        if undoButton.isHidden == showsUndo {
            undoButton.isHidden = !showsUndo
            wireFooterArrows()
        }
    }

    private var isStripFocused: Bool { tabStrip.chips.contains { isFocused($0) } }

    private var focusSpot: FocusSpot {
        if isStripFocused { return .chip }
        if let region = drawing.focusedRegion { return .region(region) }
        if let rail = Workspace.Region.allCases.first(where: { drawing.rail($0).map(isFocused) == true }) {
            return .region(rail)
        }
        return .elsewhere
    }

    private func restore(_ spot: FocusSpot) {
        layoutSubtreeIfNeeded()
        switch spot {
        case .chip: tabStrip.focusSelectedChip()
        case .region(let region): drawing.focus(region)
        case .elsewhere: break
        }
    }

    private func selectTab(_ index: Int) {
        guard form.tabs.indices.contains(index) else { return }
        let spot = focusSpot
        form.select(index)
        renderTabs()
        if case .region = spot { restore(spot) }
    }

    private func selectTab(cycling delta: Int) {
        let count = form.tabs.count
        guard count > 1 else { return }
        let spot = focusSpot
        form.select((form.selected + delta + count) % count)
        renderTabs()
        restore(spot)
    }

    private func addTab() {
        form.addTab()
        tabsChanged()
        layoutSubtreeIfNeeded()
        drawing.focus(.main)
    }

    private func removeTab(at index: Int, focusingStrip: Bool) {
        guard let message = form.removeTab(at: index) else { return }
        showNotice(message, undoable: true)
        renderTabs()
        refreshValidity()
        restore(focusingStrip ? .chip : .region(.main))
    }

    private func undoRemoval() {
        form.undoRemoval()
        showNotice(nil, undoable: false)
        renderTabs()
        refreshValidity()
        restore(.chip)
    }

    private func moveSelectedTab(by delta: Int) {
        let spot = focusSpot
        form.moveTab(at: form.selected, to: form.selected + delta)
        tabsChanged()
        if case .chip = spot { restore(spot) }
    }

    private func verticalStops() -> [NSView] {
        var stops: [NSView] = [titleField.field, folderPicker.field.field]
        if let main = drawing.stop(for: .main) { stops.append(main) }
        if let chip = tabStrip.selectedChip { stops.append(chip) }
        for row in envRows { stops.append(row.keyBox.field) }
        stops.append(addVarButton)
        if let carryStop = carryPicker.focusStop { stops.append(carryStop) }
        stops.append(addButton)
        return stops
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
        if isStripFocused || tabStrip.isAddButtonFocused { return tabStrip.selectedChip }
        if case .region = focusSpot { return drawing.stop(for: .main) }
        for row in envRows where isFocused(row.valueBox.field) || isFocused(row.removeButton) {
            return row.keyBox.field
        }
        if isFocused(folderPicker.chooseButton) { return folderPicker.field.field }
        if isFocused(cancelButton) || isFocused(deleteButton) || isFocused(undoButton) { return addButton }
        return nil
    }

    private func isFocused(_ view: NSView) -> Bool { KeyboardFocus.isFocused(view, in: focusWindow) }

    private func wireField(_ box: FieldBox) {
        box.onChange = { [weak self] in self?.refreshValidity() }
        box.onArrowUp = { [weak self] in self?.moveVertical(-1) }
        box.onArrowDown = { [weak self] in self?.moveVertical(1) }
        box.onTab = { [weak self] in self?.moveTab(1) }
        box.onBacktab = { [weak self] in self?.moveTab(-1) }
        box.onSubmit = { [weak self] in self?.submit() }
    }

    @discardableResult
    private func addEnvRow() -> EnvRow {
        let row = EnvRow { [weak self] row in self?.removeEnvRow(row) }
        wireField(row.keyBox)
        wireField(row.valueBox)
        row.removeButton.isKeyboardFocusable = true
        row.removeButton.onArrowUp = { [weak self] in self?.moveVertical(-1) }
        row.removeButton.onArrowDown = { [weak self] in self?.moveVertical(1) }
        row.removeButton.onTab = { [weak self] in self?.moveTab(1) }
        row.removeButton.onBacktab = { [weak self] in self?.moveTab(-1) }
        row.keyBox.onArrowRight = { [weak self, weak row] in self?.focus(row?.valueBox.field) }
        row.keyBox.onEnter = { [weak self, weak row] in self?.focus(row?.valueBox.field) }
        row.valueBox.onArrowLeft = { [weak self, weak row] in self?.focus(row?.keyBox.field) }
        row.valueBox.onArrowRight = { [weak self, weak row] in self?.focus(row?.removeButton) }
        row.valueBox.onEnter = { [weak self, weak row] in self?.focus(row?.removeButton) }
        row.removeButton.onArrowLeft = { [weak self, weak row] in self?.focus(row?.valueBox.field) }
        row.keyBox.onTab = { [weak self, weak row] in self?.focus(row?.valueBox.field) }
        row.valueBox.onTab = { [weak self] in self?.moveTab(1) }
        row.valueBox.onBacktab = { [weak self, weak row] in self?.focus(row?.keyBox.field) }
        envRows.append(row)
        envStack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: envStack.widthAnchor).isActive = true
        if focusWindow?.makeFirstResponder(row.keyBox.field) == true {
            layoutSubtreeIfNeeded()
            KeyboardFocus.reveal(row, among: verticalStops(), travelling: .down)
        }
        refreshValidity()
        return row
    }

    private func removeEnvRow(_ row: EnvRow) {
        envRows.removeAll { $0 === row }
        envStack.removeArrangedSubview(row)
        row.removeFromSuperview()
        focusWindow?.makeFirstResponder(addVarButton)
        refreshValidity()
    }

    private func prefill() {
        guard let ws = editingWorkspace else { return }
        titleField.setText(ws.title)
        folderPicker.setText(HomeFolder.abbreviating(ws.path.path))
        refreshNamePlaceholder()
        for key in ws.env.keys.sorted() {
            let row = addEnvRow()
            row.keyBox.setText(key)
            row.valueBox.setText(ws.env[key] ?? "")
        }
        carryPicker.setCarried(ws.carry)
    }

    private func closeForm() { cancelDiscardingChanges() }

    private func delete() {
        guard !isBusy, !isDismissing, let editingWorkspace, confirm.card == nil else { return }
        if isCheckingFolder {
            folderValidation.cancel()
            isCheckingFolder = false
        }
        let name = editingWorkspace.title
        let prompt = Self.deletePrompt(named: name)
        if let onDeleteConfirmation {
            onDeleteConfirmation(prompt) { [weak self] accepted in
                if accepted { self?.performDelete() }
            }
        } else {
            confirm.present(
                ConfirmCard(
                    prompt,
                    onCancel: { [weak self] in self?.confirm.dismiss { self?.focus(self?.deleteButton) } },
                    onConfirm: { [weak self] in self?.confirm.dismiss { self?.performDelete() } }))
        }
    }

    static func deletePrompt(named name: String) -> ConfirmPrompt {
        ConfirmPrompt(
            title: "Delete \(name)",
            body: .message("Deleting \(name) removes its tabs, layout and environment. The folder stays."),
            confirmLabel: "Delete")
    }

    private func performDelete() {
        guard let onDelete else { return }
        save(
            disabling: [addButton, deleteButton, cancelButton], errorLabel: errorLabel,
            onFailure: { [weak self] in self?.focus(self?.deleteButton) }, onSuccess: onDeleted, write: onDelete)
    }

    private var folderName: String { WorkspaceForm.folderName(folderPicker.text) }

    private var typedTitle: String { LayoutDocument.givenName(titleField.text) ?? "" }

    private var effectiveTitle: String { typedTitle.isEmpty ? folderName : typedTitle }

    private func nameEdited() {
        form.nameEdited(titleField.text)
        refreshNamePlaceholder()
        refreshValidity()
    }

    private func folderChanged() {
        if form.nameFollowsFolder { titleField.setText(folderName) }
        refreshNamePlaceholder()
        isCheckingFolder = false
        folderValidation.cancel()
        folderExists = nil
        carryPicker.workspaceFolder = nil
        refreshValidity()
        guard let folder = resolvedFolder(), !folderPicker.text.contains("\"") else { return }
        checkFolder(folder) { [weak self] in self?.refreshValidity() }
    }

    private func refreshNamePlaceholder() {
        let placeholder = folderName.isEmpty ? Self.namePlaceholder : folderName
        guard titleField.placeholder != placeholder else { return }
        titleField.setPlaceholder(placeholder)
    }

    private func submit() {
        guard !isCheckingFolder, !isBusy, !isDismissing, !isTearingDown, !confirm.isShowing else { return }
        errorLabel.clear()
        folderExists = nil
        let validation = validate(submitting: true)
        guard validation.isValid else { return validation.revealFirstInvalid() }
        guard let folder = resolvedFolder() else { return }
        isCheckingFolder = true
        checkFolder(folder) { [weak self] in
            guard let self else { return }
            self.isCheckingFolder = false
            self.submitValidatedWorkspace()
        }
    }

    private func checkFolder(_ folder: URL, then done: @escaping () -> Void) {
        folderValidation.check {
            folder
        } completion: { [weak self] _, exists in
            guard let self, !self.isDismissing, !self.isTearingDown else { return }
            self.folderExists = exists
            self.carryPicker.workspaceFolder = exists ? folder : nil
            done()
        }
    }

    private func submitValidatedWorkspace() {
        let validation = validate(submitting: true)
        guard validation.isValid else { return validation.revealFirstInvalid() }
        guard let workspace = buildWorkspace() else { return }
        save(
            disabling: [addButton, deleteButton, cancelButton], errorLabel: errorLabel,
            onFailure: { [weak self] in self?.focus(self?.addButton) }, onSuccess: { [onSaved] in onSaved(workspace) },
            write: { onSubmit(workspace, $0) })
    }

    private func reveal(tab index: Int, then focusIt: @escaping () -> Void) -> () -> Void {
        { [weak self] in
            guard let self else { return }
            self.form.select(index)
            self.renderTabs()
            self.layoutSubtreeIfNeeded()
            focusIt()
        }
    }

    private func buildWorkspace() -> Workspace? {
        let title = effectiveTitle
        guard !title.isEmpty, let folder = resolvedFolder() else { return nil }
        var env: [String: String] = [:]
        for row in envRows {
            let key = row.key.trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            env[key] = row.value.trimmingCharacters(in: .whitespaces)
        }
        let built = form.build()
        return Workspace(
            title: title, path: folder, tabs: built.tabs, focus: built.focus, env: env, carry: carryPicker.carried)
    }

    private func resolvedFolder() -> URL? {
        let text = folderPicker.text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return URL(fileURLWithPath: HomeFolder.expanding(text), isDirectory: true)
    }

    /// Rejects `=` and `"` where they cannot round-trip: the format has no escaping.
    @discardableResult
    private func validate(submitting: Bool) -> FormValidation {
        var validation = FormValidation()

        let title = effectiveTitle
        var titleMessage: String?
        if title.contains(where: { "[]#\"".contains($0) }) {
            titleMessage =
                typedTitle.isEmpty
                ? "The folder's name contains [ ] # or \". Type a name." : "Can't contain [ ] # or \"."
        } else if !title.isEmpty, existingTitles.contains(title) {
            titleMessage = "A workspace named \(title) already exists."
        } else if submitting, title.isEmpty {
            titleMessage = "Enter a workspace name."
        }
        validation.flag(titleGroup, titleMessage, at: titleField.field)

        let folderText = folderPicker.text.trimmingCharacters(in: .whitespaces)
        var folderMessage: String?
        if submitting, folderText.isEmpty {
            folderMessage = "Choose or type a workspace folder."
        } else if folderText.contains("\"") {
            folderMessage = "The path can't contain a \" character."
        } else if folderExists == false {
            folderMessage = "That folder doesn't exist."
        }
        validation.flag(folderGroup, folderMessage, at: folderPicker.field.field)

        validateTabs(into: &validation)

        func keyIsBad(_ row: EnvRow) -> Bool { row.key.contains("=") || row.key.contains("\"") }
        let badEnvRow = envRows.first { keyIsBad($0) || $0.value.contains("\"") }
        if badEnvRow == nil {
            envError.clear()
        } else {
            envError.show("Names can't use = or \" and values can't use \".")
        }
        if let badEnvRow {
            let stop = keyIsBad(badEnvRow) ? badEnvRow.keyBox.field : badEnvRow.valueBox.field
            validation.flag(true) { [weak self] in self?.focus(stop) }
        }

        return validation
    }

    private func validateTabs(into validation: inout FormValidation) {
        var messages: [String] = []
        if let index = form.tabs.firstIndex(where: { $0.name?.contains("\"") == true }) {
            messages.append("Tab names can't contain a \" character.")
            validation.flag(true, reveal: reveal(tab: index) { [weak self] in self?.tabStrip.focusSelectedChip() })
        }
        let badCommand = form.tabs.indices.lazy.compactMap { index in
            Workspace.Region.allCases.first { self.form.tabs[index].command(in: $0)?.contains("\"") == true }
                .map { (index, $0) }
        }.first
        if let (index, region) = badCommand {
            messages.append("Commands can't contain a \" character.")
            validation.flag(true, reveal: reveal(tab: index) { [weak self] in self?.drawing.focus(region) })
        }
        tabsGroup?.setMessage(messages.isEmpty ? nil : messages.joined(separator: " "))
    }

    private func refreshValidity() {
        errorLabel.clear()
        validate(submitting: false)
    }

    private static func leadingWrap(_ view: NSView) -> NSView {
        let stack = NSStackView(views: [view])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        return stack
    }
}
