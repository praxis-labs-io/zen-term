import AppKit
import TabKit

// The real tab bar over fixture tabs. One keyboard stop, whose left and right arrows change the tab.
final class SampleTabStrip: NSView {
    struct Tab {
        let title: String
        let process: ProcessIcon
        var indicator: TabChip.Indicator?
    }

    var onSelect: ((Int) -> Void)?
    var onFocusChange: ((Bool) -> Void)?

    private var tabs: [Tab] = []
    private var selection = 0
    private var hasKeyboard = false
    private lazy var bar = TabBarView(
        onSelect: { [weak self] in self?.onSelect?($0.raw) }, onClose: { _ in }, onRename: { _ in })

    var chips: [TerminalTabChip] { bar.chips }
    var chipCenterYAnchor: NSLayoutYAxisAnchor { bar.chipBandCenterYAnchor }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        bar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bar)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: TabBarView.height),
            bar.leadingAnchor.constraint(equalTo: leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: trailingAnchor),
            bar.topAnchor.constraint(equalTo: topAnchor),
            bar.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.tabGroup)
        setAccessibilityLabel("Tabs")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // A tab's id is its place, so another workspace's tabs relabel the chips where they stand.
    func render(_ tabs: [Tab], selection: Int) {
        self.tabs = tabs
        self.selection = selection
        bar.render(
            tabs.enumerated().map { index, tab in
                TabBarItem(
                    id: TabID(index), index: index + 1, title: tab.title, isActive: index == selection,
                    indicator: tab.indicator, process: tab.process, isClosable: false)
            })
        setAccessibilityValue(tabs[selection].title)
        showFocus()
    }

    private func showFocus() {
        for chip in chips { chip.showFocusRing(hasKeyboard && chip.isCurrent) }
    }

    private func keyboardChanged(_ held: Bool) {
        hasKeyboard = held
        showFocus()
        onFocusChange?(held)
    }

    // A click selects without taking the keyboard, or the example would stay paused after the pointer leaves.
    override var acceptsFirstResponder: Bool { NSApp.currentEvent?.type != .leftMouseDown }

    override func becomeFirstResponder() -> Bool {
        keyboardChanged(true)
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        keyboardChanged(false)
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        let delta: Int
        switch KeyboardFocus.key(for: event) {
        case .left: delta = -1
        case .right: delta = 1
        default: return super.keyDown(with: event)
        }
        if let next = KeyboardFocus.step(from: selection, delta: delta, count: tabs.count) { onSelect?(next) }
    }
}
