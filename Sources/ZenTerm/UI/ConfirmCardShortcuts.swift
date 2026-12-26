import AppKit
import TerminalKit

// Each shortcut's name, with its old and new keys in columns.
final class ConfirmCardShortcuts: NSView, ThemeReapplying {
    private var inks: [(label: NSTextField, level: ChromeTheme.InkLevel)] = []

    init(changes: [ShortcutChange]) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let header = [NSView(), label("Old", .muted), label("New", .muted)]
        let grid = NSGridView(
            views: [header]
                + changes.map {
                    [label(CommandCatalog.title(for: $0.action), .normal), keys($0.old), keys($0.new)]
                })
        grid.rowSpacing = ChromeMetrics.Spacing.s6
        grid.columnSpacing = ChromeMetrics.Spacing.s16
        grid.rowAlignment = .none
        grid.yPlacement = .center
        for column in 1...2 { grid.column(at: column).xPlacement = .trailing }
        grid.column(at: 0).xPlacement = .fill
        grid.translatesAutoresizingMaskIntoConstraints = false
        addSubview(grid)
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: trailingAnchor),
            grid.topAnchor.constraint(equalTo: topAnchor),
            grid.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func reapplyTheme() {
        for (label, level) in inks { label.textColor = Theme.current.chrome.ink(level) }
    }

    private func keys(_ chord: Chord?) -> NSView {
        chord.map { KeycapView(shortcut: $0.displayGlyph) } ?? label("Not set", .muted)
    }

    private func label(_ text: String, _ level: ChromeTheme.InkLevel) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = ChromeType.font(.small)
        label.lineBreakMode = .byTruncatingTail
        inks.append((label, level))
        return label
    }
}
