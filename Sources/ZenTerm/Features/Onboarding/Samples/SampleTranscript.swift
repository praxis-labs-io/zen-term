import AppKit
import ZenTermCore

// A terminal's contents in an example's pane, with no program behind them. The last row stays in view when the rows
// outgrow the pane.
final class SampleTranscript: NSView, ThemeReapplying {
    var terminal: SampleTerminal { didSet { if terminal != oldValue { update() } } }
    var onVisibilityChange: ((Bool) -> Void)?

    private static let bannerTextColumn: CGFloat = 11
    private static let promptMark = "❯ "

    var isFocused: Bool { didSet { if isFocused != oldValue { update() } } }

    private let sheet = NSView()
    private let viewport: SampleViewport
    private var cell = SampleText.cellSize
    private var rows: [(block: SampleTerminal.Block, view: NSView)] = []
    private var end: NSLayoutConstraint?
    // The row with the cursor in it. An agent's is in its composer, and the others' is under the last row.
    private var inputRow: NSView?
    private var inputText: SampleText?
    private var cursorLeading: NSLayoutConstraint?
    private var inputCursor: (over: Character?, isFocused: Bool)?
    private let composerRow = NSView()
    private var cursor: SampleCursor?
    private lazy var visibility = SampleVisibility(of: self) { [weak self] isVisible in
        self?.refreshBlink()
        self?.onVisibilityChange?(isVisible)
    }
    private var isStopped = false

    init(_ terminal: SampleTerminal, isFocused: Bool = false) {
        self.terminal = terminal
        self.isFocused = isFocused
        viewport = SampleViewport(sheet)
        super.init(frame: .zero)
        viewport.onScroll = { [weak self] in self?.hideBanner($0) }
        pin(viewport, in: self)
        let floor = terminal.composer.map { add($0) } ?? bottomAnchor
        NSLayoutConstraint.activate([
            viewport.topAnchor.constraint(equalTo: topAnchor),
            viewport.bottomAnchor.constraint(
                equalTo: floor, constant: terminal.composer == nil ? 0 : -ChromeMetrics.Spacing.s4),
        ])
        update()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // Its labels would otherwise move the window, and the pane around it takes the press.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        visibility.attach()
    }

    override func layout() {
        super.layout()
        visibility.refresh()
    }

    func refreshBlink() {
        cursor?.blink(
            visibility.isVisible && !isStopped && GeneralConfig.current.cursorBlink && !Motion.isReduceMotionEnabled())
    }

    func stopBlinking() {
        isStopped = true
        refreshBlink()
    }

    // A new font changes the cell that every row and the cursor are laid out on.
    func reapplyTheme() {
        guard SampleText.cellSize != cell else { return }
        cell = SampleText.cellSize
        inputRow?.removeFromSuperview()
        inputRow = nil
        inputText = nil
        cursorLeading = nil
        inputCursor = nil
        for row in rows { row.view.removeFromSuperview() }
        rows = []
        viewport.fitRows()
        update()
    }

    private func update() {
        let kept = zip(rows, terminal.blocks).prefix { $0.block == $1 }.count
        let blocksChanged = kept != rows.count || kept != terminal.blocks.count
        let typed = terminal.input ?? ""
        let hint = typed.isEmpty ? terminal.composer?.placeholder ?? "" : ""
        let mark = terminal.input == nil ? "" : Self.promptMark
        let tone: SampleText.Tone = terminal.composer == nil ? .prompt : .strong
        let lines: [SampleText.Line] = [
            [.init(text: mark, tone: tone), .init(text: typed), .init(text: hint, tone: .subtle)]
        ]
        let column = CGFloat(mark.count + typed.count)

        if !blocksChanged, inputRow != nil, let inputText, let cursorLeading,
            let current = inputCursor, current.over == hint.first, current.isFocused == isFocused
        {
            inputText.lines = lines
            cursorLeading.constant = SampleText.inset + column * cell.width
            refreshBlink()
            return
        }

        inputRow?.removeFromSuperview()
        end?.isActive = false
        for row in rows[kept...] { row.view.removeFromSuperview() }
        rows.removeSubrange(kept...)
        for block in terminal.blocks[kept...] {
            let view = view(for: block)
            place(view, gap: cell.height)
            rows.append((block, view))
        }
        let input = inputLine(lines: lines, hint: hint.first, column: column)
        inputRow = input
        if terminal.composer == nil {
            place(input, gap: 0)
        } else {
            pin(input, in: composerRow)
            NSLayoutConstraint.activate([
                input.topAnchor.constraint(equalTo: composerRow.topAnchor),
                input.bottomAnchor.constraint(equalTo: composerRow.bottomAnchor),
            ])
        }
        let last = terminal.composer == nil ? input : rows.last?.view
        end = last?.bottomAnchor.constraint(equalTo: sheet.bottomAnchor)
        end?.isActive = true
        refreshBlink()
    }

    // A banner leaves whole, so the figure in it is never cut through.
    private func hideBanner(_ isScrolled: Bool) {
        guard let first = rows.first, case .banner = first.block else { return }
        first.view.isHidden = isScrolled
    }

    private func place(_ view: NSView, gap: CGFloat) {
        pin(view, in: sheet)
        let above = rows.last?.view
        view.topAnchor.constraint(
            equalTo: above?.bottomAnchor ?? sheet.topAnchor, constant: above == nil ? 0 : gap
        ).isActive = true
    }

    private func inputLine(lines: [SampleText.Line], hint: Character?, column: CGFloat) -> NSView {
        let row = NSView()
        let text = SampleText(lines, wraps: false)
        let cursor = SampleCursor(over: hint, isFocused: isFocused)
        self.cursor = cursor
        inputText = text
        inputCursor = (hint, isFocused)
        row.clipsToBounds = true
        row.addSubview(text)
        row.addSubview(cursor)
        let origin = text.leadingAnchor.constraint(equalTo: row.leadingAnchor)
        origin.priority = .defaultHigh
        let leading = cursor.leadingAnchor.constraint(
            equalTo: text.leadingAnchor, constant: SampleText.inset + column * cell.width)
        cursorLeading = leading
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(equalToConstant: cell.height),
            text.topAnchor.constraint(equalTo: row.topAnchor),
            cursor.topAnchor.constraint(equalTo: row.topAnchor),
            origin,
            text.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            cursor.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor),
            leading,
        ])
        return row
    }

    private func view(for block: SampleTerminal.Block) -> NSView {
        switch block {
        case .banner(let banner): view(for: banner)
        case .request(let text): SampleRequest(text)
        case .reply(let text): SampleText([[.init(text: "● "), .init(text: text)]])
        case .working(let text): SampleText([[.init(text: "✻ \(text)", tone: .pending)]])
        case .output(let lines): SampleText(lines)
        }
    }

    private func view(for banner: SampleTerminal.Banner) -> NSView {
        let row = NSView()
        let mascot = SampleMascot(cell: cell)
        let text = SampleText(
            [
                [.init(text: "Claude Code ", tone: .strong), .init(text: "v\(banner.version)", tone: .subtle)],
                [.init(text: banner.model, tone: .subtle)], [.init(text: banner.path, tone: .subtle)],
            ], wraps: false)
        for view in [mascot, text] { row.addSubview(view) }
        NSLayoutConstraint.activate([
            mascot.topAnchor.constraint(equalTo: row.topAnchor),
            mascot.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: SampleText.inset),
            text.topAnchor.constraint(equalTo: row.topAnchor),
            text.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            text.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: cell.width * Self.bannerTextColumn),
            text.trailingAnchor.constraint(equalTo: row.trailingAnchor),
        ])
        return row
    }

    private func add(_ composer: SampleTerminal.Composer) -> NSLayoutYAxisAnchor {
        let top = Divider(strength: .divider)
        let bottom = Divider(strength: .divider)
        let status = SampleText([composer.status] + (composer.mode.isEmpty ? [] : [composer.mode]), wraps: false)
        let trailing = SampleText([composer.trailing], wraps: false)
        trailing.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        trailing.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        for view in [top, composerRow, bottom] { pin(view, in: self) }
        for view in [status, trailing] { addSubview(view) }
        let gap = ChromeMetrics.Spacing.s8
        NSLayoutConstraint.activate([
            composerRow.topAnchor.constraint(equalTo: top.bottomAnchor, constant: gap),
            bottom.topAnchor.constraint(equalTo: composerRow.bottomAnchor, constant: gap),
            status.topAnchor.constraint(equalTo: bottom.bottomAnchor, constant: gap),
            status.bottomAnchor.constraint(equalTo: bottomAnchor),
            status.leadingAnchor.constraint(equalTo: leadingAnchor),
            trailing.topAnchor.constraint(equalTo: status.topAnchor),
            trailing.leadingAnchor.constraint(equalTo: status.trailingAnchor),
            trailing.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        return top.topAnchor
    }

    private func pin(_ view: NSView, in parent: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
        ])
    }
}
