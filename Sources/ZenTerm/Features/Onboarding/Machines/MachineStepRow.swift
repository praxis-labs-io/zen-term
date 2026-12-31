import AppKit

// The whole row takes the click and the keyboard. The button only names what it does.
final class MachineStepRow: SettingsFocusRow {
    private(set) var entry: MachineStepEntry
    private let status = NSTextField(labelWithString: "")
    private let button = AppButton(variant: .muted)
    private let message = FormErrorLabel()
    var onAct: ((MachineStepEntry) -> Void)?

    init(_ entry: MachineStepEntry) {
        self.entry = entry
        super.init(Content(title: entry.title))
        status.font = ChromeType.font(.small)
        button.sitsOnFill = true
        button.setAccessibilityElement(false)
        for view in [status, button] {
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

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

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
            message.show(note.text, tone: note.tone)
        } else {
            message.clear()
            footnote = nil
        }
        var content = Content(title: entry.title, subtitleFace: entry.detailFace, leading: .process(entry.icon))
        if entry.note == nil, !entry.detail.isEmpty { content.subtitle = entry.detail }
        render(
            content, accessories: [entry.word.map { _ in status }, entry.action.map { _ in button }].compactMap(\.self))
        describeForAccessibility()
        window?.invalidateCursorRects(for: self)
    }

    private func describeForAccessibility() {
        setAccessibilityRole(entry.action == nil ? .staticText : .button)
        setAccessibilityLabel(
            [entry.action?.title, entry.title].compactMap(\.self).joined(separator: ", "))
        setAccessibilityValue(entry.word?.text)
        setAccessibilityHelp(entry.note?.text ?? entry.detail)
        setAccessibilityEnabled(canAct || entry.action == nil)
    }
}
