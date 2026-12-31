import AppKit

// What a shortcut does, with its keys opposite. It hides while nothing is bound to it.
final class StepShortcutRow: NSStackView, ThemeReapplying {
    private let shortcut: StepShortcut
    private let label = NSTextField(labelWithString: "")

    init(_ shortcut: StepShortcut) {
        self.shortcut = shortcut
        super.init(frame: .zero)
        label.stringValue = shortcut.does
        label.font = ChromeType.font(.body)
        setViews([label], in: .leading)
        let height = ChromeMetrics.StepCards.shortcutRow
        edgeInsets = NSEdgeInsets(
            top: 0, left: ChromeMetrics.Spacing.controlInset, bottom: 0, right: (height - ChromeMetrics.Height.xs) / 2)
        heightAnchor.constraint(equalToConstant: height).isActive = true
        reapplyTheme()
        reapplyKeymap()
        NotificationCenter.default.addObserver(
            self, selector: #selector(reapplyKeymap), name: .configDidChange, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func reapplyTheme() { label.textColor = Theme.current.chrome.ink(.subtle) }

    @objc private func reapplyKeymap() {
        let keys = shortcut.keys
        isHidden = keys == nil
        setViews(keys.map { [KeycapView(shortcut: $0)] } ?? [], in: .trailing)
    }
}
