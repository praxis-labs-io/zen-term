import AppKit

final class SettingsSupportActions {
    var isDismissing = false
    private let openURL: (URL) -> String?
    private let export: () -> Void

    init(openURL: @escaping (URL) -> String?, export: @escaping () -> Void) {
        self.openURL = openURL
        self.export = export
    }

    func submit(draft: SettingsSupportDraft, report: SystemReport) -> String? {
        guard !isDismissing, let issue = draft.issue(report: report) else { return nil }
        return openURL(issue.url)
    }

    func exportDiagnostics() {
        guard !isDismissing else { return }
        export()
    }
}

struct SettingsSupportDraft: Equatable {
    var title: String
    var whatHappened: String

    var isEmpty: Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || whatHappened.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func issue(report: SystemReport) -> IssueReport? {
        guard !isEmpty else { return nil }
        return IssueReport(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            whatHappened: whatHappened.trimmingCharacters(in: .whitespacesAndNewlines), report: report)
    }
}

final class SettingsSupportSection: SettingsSection {
    let landing: SettingsLanding = .support
    static let rowDescriptions: [SettingsRowDescription] = [
        .init(name: "Title", description: "A short summary of the issue", group: "Report an Issue", focusKey: "title"),
        .init(
            name: "What happened", description: "Describe the issue", group: "Report an Issue",
            focusKey: "what-happened"),
        .init(
            name: "Environment", description: "System information included with the report", group: "Report an Issue",
            focusKey: "environment"),
    ]
    let rows: [SettingsRowDescription] = SettingsSupportSection.rowDescriptions
    var footer: ModalActionBar?
    var onExitToNav: (() -> Void)?

    private let report: SystemReport
    private let actions: SettingsSupportActions
    private let titleField = FieldBox(placeholder: "A short summary")
    private let whatHappened = TextAreaBox(placeholder: "What went wrong, and what you expected instead")
    private let errorLabel = FormErrorLabel(maximumLines: 3)
    private let envText = NSTextField(wrappingLabelWithString: "")
    private let envNote = NSTextField(labelWithString: "Sent with your report")
    private var titleGroup: LabeledField?
    private var whatGroup: LabeledField?
    private let openButton = ModalShell.submitButton(title: "Open on GitHub")
    private let exportButton = AppButton(title: "Export Diagnostics…", variant: .secondary)
    private var openingInputs: SettingsSupportDraft
    private var detail: NSView?
    private var isDismissing = false

    var hasUnsavedChanges: Bool { inputs != openingInputs }
    private var inputs: SettingsSupportDraft {
        SettingsSupportDraft(title: titleField.text, whatHappened: whatHappened.text)
    }

    convenience init(onClose: @escaping () -> Void, onExportDiagnostics: @escaping () -> Void) {
        self.init(
            report: .current(),
            onOpenURL: { url in
                guard NSWorkspace.shared.open(url) else { return "Couldn't open your browser." }
                onClose()
                return nil
            }, onExportDiagnostics: onExportDiagnostics)
    }

    init(
        report: SystemReport,
        onOpenURL: @escaping (URL) -> String?, onExportDiagnostics: @escaping () -> Void
    ) {
        self.report = report
        actions = SettingsSupportActions(openURL: onOpenURL, export: onExportDiagnostics)
        openingInputs = SettingsSupportDraft(title: "", whatHappened: "")
        footer = nil
        buildFooter()
        openingInputs = inputs
    }

    func makeDetailView() -> NSView {
        if let detail { return detail }
        wireField(titleField)
        titleField.onEnter = { [weak self] in self?.moveVertical(1) }
        let titleGroup = LabeledField(caption: SectionCaption("Title", required: true), control: titleField)
        self.titleGroup = titleGroup

        whatHappened.onChange = { [weak self] in self?.refreshValidity() }
        whatHappened.onArrowUp = { [weak self] in self?.moveVertical(-1) }
        whatHappened.onArrowDown = { [weak self] in self?.moveVertical(1) }
        whatHappened.onTab = { [weak self] in self?.focus(self?.exportButton) }
        whatHappened.onBacktab = { [weak self] in self?.moveTab(-1) }
        whatHappened.onSubmit = { [weak self] in self?.submit() }
        let whatGroup = LabeledField(caption: SectionCaption("What happened", required: true), control: whatHappened)
        self.whatGroup = whatGroup

        envText.stringValue = report.plainText
        envText.font = ChromeType.font(.caption, face: .mono)
        envText.textColor = Theme.current.chrome.ink(.muted)
        envText.isSelectable = true
        envText.applyThemedEditor()
        envNote.font = ChromeType.font(.caption)
        envNote.textColor = Theme.current.chrome.ink(.muted)
        let environment = SettingsGroup(title: "Environment")
        environment.contentStack.addArrangedSubview(envText)
        envText.widthAnchor.constraint(equalTo: environment.contentStack.widthAnchor).isActive = true
        let body = NSStackView(views: [titleGroup, whatGroup, environment, envNote, errorLabel])
        body.orientation = .vertical
        body.alignment = .centerX
        body.spacing = SettingsDetail.groupGap
        environment.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        for field in [titleGroup, whatGroup, envNote, errorLabel] {
            SettingsDetail.pinToListContent(field, in: body)
        }
        body.setCustomSpacing(ChromeMetrics.Spacing.s6, after: environment)
        body.translatesAutoresizingMaskIntoConstraints = false
        let scroll = SettingsDetail.scroll(for: body, outset: SettingsDetail.listOutset)
        detail = scroll
        return scroll
    }

    func detailStops() -> [NSView] {
        var stops: [NSView] = [titleField.field, whatHappened.textView, exportButton]
        if openButton.isEnabled { stops.append(openButton) }
        return stops
    }
    func focusRow(_ row: SettingsRowDescription) {
        let target: NSView?
        if row.focusKey == "title" {
            target = titleField.field
        } else if row.focusKey == "what-happened" {
            target = whatHappened.textView
        } else if row.focusKey == "environment" {
            target = envText
        } else {
            target = nil
        }
        guard let target else { return }
        target.window?.makeFirstResponder(target)
        KeyboardFocus.reveal(target, among: detailStops())
    }
    func sectionWillHide() {}
    func sectionWillDismiss() {
        isDismissing = true
        actions.isDismissing = true
    }
    func reapplyTheme() {
        let chrome = Theme.current.chrome
        envText.textColor = chrome.ink(.muted)
        envText.applyThemedEditor()
        envNote.textColor = chrome.ink(.muted)
    }

    private func buildFooter() {
        exportButton.onTap = { [weak self] in
            self?.actions.exportDiagnostics()
        }
        openButton.isEnabled = false
        openButton.onTap = { [weak self] in self?.submit() }
        for button in [exportButton, openButton] {
            button.isKeyboardFocusable = true
            button.onArrowUp = { [weak self] in self?.moveVertical(-1) }
            button.onArrowDown = { [weak self] in self?.moveVertical(1) }
        }
        exportButton.onArrowLeft = { [weak self] in self?.onExitToNav?() }
        exportButton.onArrowRight = { [weak self] in self?.moveVertical(1) }
        openButton.onArrowLeft = { [weak self] in self?.focus(self?.exportButton) }
        exportButton.onTab = { [weak self] in self?.moveTab(1) }
        exportButton.onBacktab = { [weak self] in self?.focus(self?.whatHappened.textView) }
        openButton.onTab = { [weak self] in self?.moveTab(1) }
        openButton.onBacktab = { [weak self] in self?.focus(self?.exportButton) }
        footer = ModalActionBar(leading: [exportButton], trailing: [openButton])
    }

    func focusInitialResponder() { titleField.field.window?.makeFirstResponder(titleField.field) }

    private func focus(_ view: NSView?) { view?.window?.makeFirstResponder(view) }
    private func isFocused(_ view: NSView) -> Bool { KeyboardFocus.isFocused(view, in: titleField.field.window) }

    private func moveVertical(_ delta: Int) { moveFocus(delta, wrap: false) }
    private func moveTab(_ delta: Int) { moveFocus(delta, wrap: true) }

    private func moveFocus(_ delta: Int, wrap: Bool) {
        let stops = detailStops()
        let anchor = stops.firstIndex(where: isFocused)
        guard let next = KeyboardFocus.step(from: anchor, delta: delta, count: stops.count, wrap: wrap) else { return }
        focus(stops[next])
    }

    private func wireField(_ box: FieldBox) {
        box.onChange = { [weak self] in self?.refreshValidity() }
        box.onArrowUp = { [weak self] in self?.moveVertical(-1) }
        box.onArrowDown = { [weak self] in self?.moveVertical(1) }
        box.onTab = { [weak self] in self?.moveTab(1) }
        box.onBacktab = { [weak self] in self?.moveTab(-1) }
        box.onSubmit = { [weak self] in self?.submit() }
    }
    private func submit() {
        guard !isDismissing else { return }
        errorLabel.clear()
        let validation = validate(submitting: true)
        guard validation.isValid else { return validation.revealFirstInvalid() }
        if let failure = actions.submit(draft: inputs, report: report) {
            errorLabel.show(failure)
            focus(openButton)
        }
    }
    @discardableResult
    private func validate(submitting: Bool) -> FormValidation {
        var validation = FormValidation()
        let title = titleField.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let what = whatHappened.text.trimmingCharacters(in: .whitespacesAndNewlines)
        validation.flag(
            titleGroup, submitting && title.isEmpty ? "Add a title." : nil, at: titleField.field)
        validation.flag(
            whatGroup, submitting && what.isEmpty ? "Describe what happened." : nil, at: whatHappened.textView)
        return validation
    }
    private func refreshValidity() {
        openButton.isEnabled = !inputs.isEmpty
        errorLabel.clear()
        validate(submitting: false)
    }
}
