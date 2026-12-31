import AppKit

// The row handles its primary action. Remove and Show Details take their own clicks.
final class MachineStepRow: SettingsFocusRow {
    private(set) var entry: MachineStepEntry
    private let status = NSTextField(labelWithString: "")
    private let button = AppButton(variant: .muted)
    private let message = FormErrorLabel()
    private let remove = AppButton(title: "Remove", variant: .muted)
    private let disclosure = AppButton(title: "Show Details", variant: .muted)
    private var expanded = false
    var onRemove: ((String) -> Void)?
    private var secondary: [AppButton] {
        guard case .edit = entry.action else { return [] }
        return entry.details == nil ? [remove] : [disclosure, remove]
    }
    var focusStops: [NSView] { [self] + secondary }
    var onAct: ((MachineStepEntry) -> Void)?

    init(_ entry: MachineStepEntry) {
        self.entry = entry
        super.init(Content(title: entry.title))
        status.font = ChromeType.font(.small)
        button.sitsOnFill = true
        button.setAccessibilityElement(false)
        remove.onTap = { [weak self] in
            guard let self, case .edit = self.entry.action else { return }
            onRemove?(self.entry.id)
        }
        disclosure.onTap = { [weak self] in
            self?.expanded.toggle()
            self?.update()
        }
        for action in [remove, disclosure] {
            action.sitsOnFill = true
            action.isKeyboardFocusable = true
        }
        for view in [status, button, remove, disclosure] {
            view.setContentHuggingPriority(.required, for: .horizontal)
            view.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        onChoose = { [weak self] in
            guard let self, canAct else { return }
            onAct?(self.entry)
        }
        heightAnchor.constraint(greaterThanOrEqualToConstant: ChromeMetrics.StepCards.row).isActive = true
        update()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var canAct: Bool { entry.action != nil && entry.isEnabled }

    override var acceptsFirstResponder: Bool { canAct && super.acceptsFirstResponder }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return secondary.first { hit === $0 || hit.isDescendant(of: $0) } ?? self
    }

    override func resetCursorRects() {
        if canAct { super.resetCursorRects() }
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { (enclosingScrollView as? FadingScrollView)?.reveal(self) }
        return accepted
    }

    override func reapplyTheme() {
        super.reapplyTheme()
        status.textColor = entry.word?.ink(in: Theme.current.chrome)
    }

    func show(_ entry: MachineStepEntry) {
        guard entry != self.entry else { return }
        if entry.details != self.entry.details { expanded = false }
        self.entry = entry
        update()
    }

    private func update() {
        status.stringValue = entry.word?.text ?? ""
        status.textColor = entry.word?.ink(in: Theme.current.chrome)
        if let action = entry.action { button.setTitle(action.title) }
        button.isEnabled = entry.isEnabled
        if let note = entry.note {
            footnote = message
            disclosure.setTitle(expanded ? "Hide Details" : "Show Details")
            let details = expanded ? entry.details : nil
            message.show([note.text, details].compactMap { $0 }.joined(separator: "\n"), tone: note.tone)
        } else {
            message.clear()
            footnote = nil
        }
        var content = Content(title: entry.title, subtitleFace: entry.detailFace, leading: .process(entry.icon))
        if entry.note == nil || !secondary.isEmpty, !entry.detail.isEmpty { content.subtitle = entry.detail }
        var actions: [NSView] = secondary
        if entry.word != nil { actions.append(status) }
        if entry.action != nil { actions.append(button) }
        render(content, accessories: actions)
        describeForAccessibility()
        window?.invalidateCursorRects(for: self)
    }

    private func describeForAccessibility() {
        setAccessibilityRole(entry.action == nil ? .staticText : .button)
        setAccessibilityCustomActions(
            secondary.map { action in
                NSAccessibilityCustomAction(name: action.title) { [weak action] in
                    action?.onTap()
                    return action != nil
                }
            })
        setAccessibilityLabel(
            [entry.action?.title, entry.title].compactMap(\.self).joined(separator: ", "))
        setAccessibilityValue(entry.word?.text)
        setAccessibilityHelp(entry.note == nil ? entry.detail : message.stringValue)
        setAccessibilityEnabled(canAct || entry.action == nil)
    }
}
