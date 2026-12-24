import AppKit

final class PickersView: NSView, ThemeReapplying {
    private typealias Space = ChromeMetrics.Spacing
    // Tall enough that the card keeps its full height inside the margin a modal leaves.
    private static let stageHeight = (PaletteOverlay.fullHeight / 0.92).rounded(.up)

    private(set) var selected: PickerExample
    private let onSelect: (PickerExample) -> Void
    private let pickers: [PickerExample: PaletteOverlay]
    private(set) var picker: PaletteOverlay
    private let heading = ShowcaseHeading("Find your way around")
    private let explanation = NSTextField(labelWithString: "")
    private let shortcutRow = NSStackView()
    private let stage = NSView()
    private let receipt = NSTextField(labelWithString: "")
    private lazy var selector = SegmentedControl(
        options: PickerExample.allCases.map(\.title),
        selectedIndex: PickerExample.allCases.firstIndex(of: selected) ?? 0
    ) { [weak self] in self?.select(PickerExample.allCases[$0]) }
    private var hasArrived = false

    var focusStops: [NSView] { PickerExample.allCases.compactMap { pickers[$0]?.queryField } + [selector] }

    init(selected: PickerExample, onSelect: @escaping (PickerExample) -> Void) {
        self.selected = selected
        self.onSelect = onSelect
        var report: (String) -> Void = { _ in }
        var cancel: () -> Void = {}
        func build(_ example: PickerExample) -> PaletteOverlay {
            PickerFixtures.picker(example, report: { report($0) }, onCancel: { cancel() })
        }
        let shown = build(selected)
        var built = [selected: shown]
        for example in PickerExample.allCases where example != selected { built[example] = build(example) }
        picker = shown
        pickers = built
        super.init(frame: .zero)
        report = { [weak self] in self?.receipt.stringValue = "Example only: \($0)" }
        cancel = { [weak self] in self?.cancel() }
        for sample in built.values {
            NotificationCenter.default.addObserver(
                self, selector: #selector(clearReceipt), name: NSControl.textDidChangeNotification,
                object: sample.queryField)
        }
        selector.onArrowUp = { [weak self] in self?.focusQuery() }
        assemble()
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func assemble() {
        explanation.font = ChromeType.Showcase.supporting
        receipt.font = ChromeType.font(.caption)
        receipt.lineBreakMode = .byTruncatingTail
        receipt.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        shortcutRow.orientation = .horizontal
        shortcutRow.spacing = Space.s8
        shortcutRow.setHuggingPriority(.required, for: .horizontal)
        shortcutRow.wantsLayer = true
        stage.wantsLayer = true
        for example in PickerExample.allCases {
            guard let picker = pickers[example] else { continue }
            picker.isHidden = example != selected
            stage.addSubview(picker)
            NSLayoutConstraint.activate([
                picker.leadingAnchor.constraint(equalTo: stage.leadingAnchor),
                picker.trailingAnchor.constraint(equalTo: stage.trailingAnchor),
                picker.topAnchor.constraint(equalTo: stage.topAnchor),
                picker.bottomAnchor.constraint(equalTo: stage.bottomAnchor),
            ])
        }
        let stack = NSStackView(views: [heading, shortcutRow, stage, receipt, selector])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = Space.s8
        stack.setCustomSpacing(Space.s6, after: heading)
        stack.setCustomSpacing(Space.s32, after: shortcutRow)
        for view in [self, stack, stage] { view.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(stack)
        let width = stage.widthAnchor.constraint(equalToConstant: ChromeMetrics.Modal.wide)
        // Below the window's own size, so a narrow window narrows the picker instead of growing.
        width.priority = .dragThatCannotResizeWindow
        NSLayoutConstraint.activate([
            width,
            stage.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
            stage.heightAnchor.constraint(equalToConstant: Self.stageHeight),
            heading.widthAnchor.constraint(equalTo: stack.widthAnchor),
            receipt.heightAnchor.constraint(equalToConstant: ChromeMetrics.Height.xs),
            receipt.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Space.s32),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Space.s32),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: Space.s16),
        ])
    }

    func select(_ example: PickerExample) {
        guard example != selected, let next = pickers[example] else { return }
        let previous = picker
        let highlight = previous.selectionFrameInWindow
        let followsQuery = window.map { KeyboardFocus.isFocused(previous.queryField, in: $0) } ?? false
        selected = example
        picker = next
        let index = PickerExample.allCases.firstIndex(of: example) ?? 0
        if selector.selectedIndex != index { selector.select(index) }
        for layer in [stage.layer, shortcutRow.layer].compactMap({ $0 }) { Motion.crossfade(layer) }
        previous.isHidden = true
        settle(previous)
        picker.resetQuery()
        picker.isHidden = false
        receipt.stringValue = ""
        showShortcut()
        layoutSubtreeIfNeeded()
        if followsQuery || window?.firstResponder === window { focusQuery() }
        if let highlight { picker.glideSelection(fromWindow: highlight) }
        arrive(picker, after: 0)
        onSelect(example)
    }

    func focusQuery() { picker.focusQuery() }

    @objc private func clearReceipt() { receipt.stringValue = "" }

    private func cancel() {
        if picker.queryField.stringValue.isEmpty {
            window?.cancelOperation(nil)
        } else {
            clearReceipt()
            picker.resetQuery()
        }
    }

    // The frame opens before its rows.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !hasArrived else { return }
        hasArrived = true
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil else { return }
            self.picker.animateIn()
            self.arrive(self.picker, after: Motion.Pickers.opening)
        }
    }

    private func arrive(_ picker: PaletteOverlay, after delay: CFTimeInterval) {
        for (order, row) in picker.rowViews.enumerated() { Motion.Pickers.arrive(row, order: order, after: delay) }
    }

    private func settle(_ picker: PaletteOverlay) {
        for row in picker.rowViews { Motion.Pickers.settle(row) }
    }

    func stopMotion() {
        hasArrived = true
        for picker in pickers.values { settle(picker) }
        for layer in [stage.layer, shortcutRow.layer].compactMap({ $0 }) { layer.removeAllAnimations() }
    }

    private func showShortcut() {
        explanation.stringValue = selected.explanation
        let keycap = selected.shortcut.isEmpty ? nil : KeycapView(shortcut: selected.shortcut)
        for view in shortcutRow.arrangedSubviews { view.removeFromSuperview() }
        for view in [explanation, keycap].compactMap({ $0 }) { shortcutRow.addArrangedSubview(view) }
    }

    func reapplyTheme() {
        explanation.textColor = Theme.current.chrome.ink(.subtle)
        receipt.textColor = Theme.current.chrome.ink(.muted)
        showShortcut()
    }
}
