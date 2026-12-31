import AppKit

final class MachineStepRow: SettingsFocusRow {
    private(set) var entry: MachineStepEntry
    private let status = NSTextField(labelWithString: "")
    private let button = AppButton(variant: .muted)
    private let message = FormErrorLabel()
    private let actionsMenu = RowMenu()
    private lazy var more = IconButton(symbol: "ellipsis", accessibilityLabel: "Machine Actions") { [weak self] in
        self?.showActions()
    }
    private var expanded = false
    private var hasActions: Bool {
        if case .edit = entry.action { return true }
        return false
    }
    var focusStops: [NSView] { hasActions ? [self, more] : [self] }
    var onRemove: ((String) -> Void)?
    var onAct: ((MachineStepEntry) -> Void)?

    init(_ entry: MachineStepEntry) {
        self.entry = entry
        super.init(Content(title: entry.title))
        status.font = ChromeType.font(.small)
        button.sitsOnFill = true
        button.setAccessibilityElement(false)
        more.isKeyboardFocusable = true
        actionsMenu.onOpenChanged = { [weak self] in self?.more.isActive = $0 }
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

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if hasActions, hit === more || hit.isDescendant(of: more) { return more }
        return self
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
        actionsMenu.close()
        if entry.details != self.entry.details { expanded = false }
        self.entry = entry
        update()
    }

    private func showActions() {
        guard hasActions else { return }
        var items: [RowMenu.Item] = []
        if canAct {
            items.append(RowMenu.Item(title: "Edit…", shortcut: nil) { [weak self] in self?.onChoose() })
        }
        if entry.details != nil {
            let title = expanded ? "Hide Details" : "Show Details"
            items.append(
                RowMenu.Item(title: title, shortcut: nil) { [weak self] in
                    self?.expanded.toggle()
                    self?.update()
                })
        }
        let remove = RowMenu.Item(title: "Remove", shortcut: nil, isDestructive: true) { [weak self] in
            guard let self, hasActions else { return }
            onRemove?(entry.id)
        }
        actionsMenu.open([items, [remove]], from: more, highlightingFirst: NSApp.currentEvent?.type == .keyDown)
    }

    private func update() {
        onSecondaryClick = hasActions ? { [weak self] _ in self?.showActions() } : nil
        status.stringValue = entry.word?.text ?? ""
        status.textColor = entry.word?.ink(in: Theme.current.chrome)
        if let action = entry.action { button.setTitle(action.title) }
        button.isEnabled = entry.isEnabled
        if let note = entry.note {
            footnote = message
            let details = expanded ? entry.details : nil
            message.show([note.text, details].compactMap { $0 }.joined(separator: "\n"), tone: note.tone)
        } else {
            message.clear()
            footnote = nil
        }
        var content = Content(title: entry.title, subtitleFace: entry.detailFace, leading: .process(entry.icon))
        if entry.note == nil || hasActions, !entry.detail.isEmpty { content.subtitle = entry.detail }
        var actions: [NSView] = []
        if entry.word != nil { actions.append(status) }
        if entry.action != nil { actions.append(hasActions ? more : button) }
        render(content, accessories: actions)
        describeForAccessibility()
        window?.invalidateCursorRects(for: self)
    }

    private func describeForAccessibility() {
        setAccessibilityRole(entry.action == nil ? .staticText : .button)
        let menuAction = NSAccessibilityCustomAction(name: "Machine Actions") { [weak self] in
            self?.showActions()
            return self != nil
        }
        setAccessibilityCustomActions(hasActions ? [menuAction] : [])
        setAccessibilityLabel(
            [entry.action?.title, entry.title].compactMap(\.self).joined(separator: ", "))
        setAccessibilityValue(entry.word?.text)
        setAccessibilityHelp(entry.note == nil ? entry.detail : message.stringValue)
        setAccessibilityEnabled(canAct || entry.action == nil)
    }
}
