import AppKit

final class PickersView: NSView, ThemeReapplying {
    private typealias Size = ChromeMetrics.StepCards
    private(set) var selected: PickerExample
    private let open: () -> OpenWorkspaces
    private let onSelect: (PickerExample) -> Void
    private(set) lazy var picker = build(selected)
    private let shortcut = NSStackView()
    private let stage = NSView()
    private let receipt = NSTextField(labelWithString: "")
    private lazy var selector = SegmentedControl(
        options: PickerExample.allCases.map(\.title),
        selectedIndex: PickerExample.allCases.firstIndex(of: selected) ?? 0
    ) { [weak self] in self?.select(PickerExample.allCases[$0]) }

    var focusStops: [NSView] { [selector, picker.queryField] }

    init(
        selected: PickerExample, open: @escaping () -> OpenWorkspaces, onSelect: @escaping (PickerExample) -> Void
    ) {
        self.selected = selected
        self.open = open
        self.onSelect = onSelect
        super.init(frame: .zero)
        selector.onArrowDown = { [weak self] in self?.focusQuery() }
        assemble()
        reapplyTheme()
        reapplyKeymap()
        clearReceipt()
        NotificationCenter.default.addObserver(
            self, selector: #selector(reapplyKeymap), name: .configDidChange, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func build(_ example: PickerExample) -> PaletteOverlay {
        let picker = PickerFixtures.picker(
            example, open: open, report: { [weak self] in self?.receipt.stringValue = "Example only: \($0)" },
            onCancel: { [weak self] in self?.clearQuery() })
        NotificationCenter.default.addObserver(
            self, selector: #selector(clearReceipt), name: NSControl.textDidChangeNotification,
            object: picker.queryField)
        return picker
    }

    private func assemble() {
        receipt.font = ChromeType.font(.caption)
        receipt.lineBreakMode = .byTruncatingTail
        receipt.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for view in [selector, shortcut, stage, receipt] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let insets = Size.pieceInsets
        NSLayoutConstraint.activate([
            selector.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
            selector.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            shortcut.centerYAnchor.constraint(equalTo: selector.centerYAnchor),
            shortcut.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
            stage.topAnchor.constraint(equalTo: selector.bottomAnchor, constant: ChromeMetrics.Spacing.s12),
            stage.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            stage.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
            stage.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -insets.bottom),
            receipt.centerXAnchor.constraint(equalTo: centerXAnchor),
            receipt.widthAnchor.constraint(lessThanOrEqualTo: stage.widthAnchor),
            receipt.centerYAnchor.constraint(equalTo: bottomAnchor, constant: -insets.bottom / 2),
        ])
        mount(picker)
    }

    private func mount(_ picker: PaletteOverlay) {
        stage.addSubview(picker)
        NSLayoutConstraint.activate([
            picker.leadingAnchor.constraint(equalTo: stage.leadingAnchor),
            picker.trailingAnchor.constraint(equalTo: stage.trailingAnchor),
            picker.topAnchor.constraint(equalTo: stage.topAnchor),
            picker.bottomAnchor.constraint(equalTo: stage.bottomAnchor),
        ])
    }

    func select(_ example: PickerExample) {
        guard example != selected else { return }
        let previous = picker
        let followsQuery = window.map { KeyboardFocus.isFocused(previous.queryField, in: $0) } ?? false
        selected = example
        picker = build(example)
        mount(picker)
        if followsQuery { focusQuery() }
        previous.removeFromSuperview()
        clearReceipt()
        reapplyKeymap()
        picker.animateIn()
        onSelect(example)
    }

    func focusQuery() { picker.focusQuery() }

    // The window behind setup can open after this does, and brings the person's workspaces with it.
    func refresh() {
        let open = open()
        guard let sample = picker as? RepoPickerOverlay else { return }
        if sample.refreshSample(open) { clearReceipt() }
    }

    @objc private func clearReceipt() {
        receipt.stringValue = selected == .workspaces && open().isLoading ? "Loading workspaces…" : ""
    }

    private func clearQuery() {
        clearReceipt()
        picker.resetQuery()
    }

    @objc private func reapplyKeymap() {
        let keys = selected.shortcut
        shortcut.setViews(keys.isEmpty ? [] : [KeycapView(shortcut: keys)], in: .trailing)
    }

    func reapplyTheme() { receipt.textColor = Theme.current.chrome.ink(.muted) }
}
