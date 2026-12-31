import AppKit

final class StepShortcutList: NSStackView {
    init() {
        super.init(frame: .zero)
        let rows = StepShortcut.allCases.map { StepShortcutRow($0) }
        let list = NSStackView(views: rows)
        list.orientation = .vertical
        list.spacing = 0
        for row in rows { row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true }
        orientation = .vertical
        spacing = ChromeMetrics.Spacing.s6
        for item in [SectionCaption("Shortcuts to know"), list] {
            addArrangedSubview(item)
            item.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
        reapplyKeymap()
        NotificationCenter.default.addObserver(
            self, selector: #selector(reapplyKeymap), name: .configDidChange, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func reapplyKeymap() {
        isHidden = StepShortcut.allCases.allSatisfy { $0.keys == nil }
    }
}
