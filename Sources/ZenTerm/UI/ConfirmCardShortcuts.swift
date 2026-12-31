import AppKit
import TerminalKit
import ZenTermCore

// Each shortcut's name, with its old and new keys in columns, scrolling in a window too short for them.
final class ConfirmCardShortcuts: NSView, ThemeReapplying {
    private var inks: [(label: NSTextField, level: ChromeTheme.InkLevel)] = []

    init(changes: [ShortcutChange]) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let header = [NSView(), label("Old", .muted), label("New", .muted)]
        let grid = NSGridView(
            views: [header]
                + changes.map {
                    [name(of: $0.action), keys($0.old), keys($0.new)]
                })
        grid.rowSpacing = ChromeMetrics.Spacing.s6
        grid.columnSpacing = ChromeMetrics.Spacing.s16
        grid.rowAlignment = .none
        grid.yPlacement = .center
        for column in 1...2 { grid.column(at: column).xPlacement = .trailing }
        grid.column(at: 0).xPlacement = .fill
        grid.translatesAutoresizingMaskIntoConstraints = false
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(grid)
        let scroll = FadingScrollView(document: document)
        let clip = scroll.contentView
        addSubview(scroll)
        let fit = scroll.heightAnchor.constraint(equalTo: document.heightAnchor)
        fit.priority = .dragThatCannotResizeWindow
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            grid.topAnchor.constraint(equalTo: document.topAnchor),
            grid.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            document.topAnchor.constraint(equalTo: clip.topAnchor),
            document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            document.widthAnchor.constraint(equalTo: clip.widthAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            fit,
        ])
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func reapplyTheme() {
        for (label, level) in inks { label.textColor = Theme.current.chrome.ink(level) }
    }

    private func name(of action: KeyAction) -> NSView {
        let name = label(CommandCatalog.title(for: action), .normal)
        name.setContentHuggingPriority(.fittingSizeCompression, for: .horizontal)
        return name
    }

    private func keys(_ chord: KeyChord?) -> NSView {
        let keys = chord.map { KeycapView(shortcut: $0.displayGlyph) } ?? label("Not set", .muted)
        keys.setContentHuggingPriority(.required, for: .horizontal)
        return keys
    }

    private func label(_ text: String, _ level: ChromeTheme.InkLevel) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = ChromeType.font(.small)
        label.lineBreakMode = .byTruncatingTail
        inks.append((label, level))
        return label
    }
}
