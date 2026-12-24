import AppKit

// lazygit's screen over a sample repository, drawn on the terminal's own cells so a new size moves whole characters.
// One keyboard stop, whose up and down arrows change the file.
final class LazygitView: NSView, ThemeReapplying {
    var onSelect: ((Int) -> Void)?
    // Off while its float leaves, so neither the keyboard nor a held click reaches a view about to go.
    var isOpen = false

    private static let listColumn = 2
    private static let status: [SampleText.Line] = [
        [.init(text: "✓ ", tone: .success), .init(text: "pulse → "), .init(text: "main", tone: .success)]
    ]
    private static let branches: [SampleText.Line] = [
        [.init(text: "  * ", tone: .success), .init(text: "main "), .init(text: "✓", tone: .success)],
        [.init(text: " 2d ", tone: .place), .init(text: "feature/uptime")],
    ]
    private static let commits: [SampleText.Line] = [
        ("98c013f", "Add check worker"), ("21a780c", "Log timeouts"), ("04b97de", "Fix retry delay"),
        ("c61f2aa", "Store check results"), ("7be0d43", "Add incident list"), ("1f95a08", "Start status page"),
    ].map { [.init(text: $0.0, tone: .pending), .init(text: " ○ ", tone: .success), .init(text: $0.1)] }
    private static let hints = ["Stage: <space>", "Commit: c", "Discard: d", "Keybindings: ?"]

    private var files: [SampleChange] = []
    private var selection = 0
    private var rows: [LazygitFileRow] = []
    private var grid = LazygitGrid(columns: 0, rows: 0)

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel("Changed files")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    func show(_ files: ArraySlice<SampleChange>, selection: Int) {
        if self.files != Array(files) {
            let kept = zip(self.files, files).prefix { $0 == $1 }.count
            for row in rows[kept...] { row.removeFromSuperview() }
            let added = files.enumerated().dropFirst(kept).map { index, change in
                LazygitFileRow(change) { [weak self] in if self?.isOpen == true { self?.onSelect?(index) } }
            }
            for row in added { addSubview(row) }
            rows = Array(rows[..<kept]) + added
            self.files = Array(files)
            needsLayout = true
        }
        self.selection = selection
        for (index, row) in rows.enumerated() { row.isSelected = index == selection }
        setAccessibilityValue(diffText)
        showFocus()
        needsDisplay = true
    }

    private var diffText: String {
        guard files.indices.contains(selection) else { return "" }
        return ([files[selection].path] + files[selection].patch).joined(separator: "\n")
    }

    func reapplyTheme() {
        needsLayout = true
        needsDisplay = true
    }

    // A theme change skips a view outside a window, and a minimized lazygit is one.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        reapplyTheme()
        for row in rows { row.reapplyTheme() }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let cell = SampleText.cellSize
        grid = LazygitGrid(columns: Int(bounds.width / cell.width), rows: Int(bounds.height / cell.height))
        guard let list = grid.cells(.files) else { return }
        for (line, entry) in fileLines.enumerated() {
            guard case .file(let index) = entry else { continue }
            rows[index].isHidden = line >= list.textRows
            rows[index].frame = NSRect(
                x: CGFloat(list.column + 1) * cell.width, y: CGFloat(list.row + 1 + line) * cell.height,
                width: CGFloat(list.textColumns) * cell.width, height: cell.height)
        }
    }

    private enum FileLine {
        case folder(String)
        case file(Int)
    }

    private var fileLines: [FileLine] {
        var folder: String?
        return files.enumerated().flatMap { index, change -> [FileLine] in
            defer { folder = change.folder }
            return (change.folder == folder ? [] : [.folder(change.folder)]) + [.file(index)]
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        for (panel, cells) in grid.panels {
            drawBorder(of: panel, in: cells)
            for (index, line) in lines(of: panel, in: cells).prefix(cells.textRows).enumerated() {
                Self.draw(line, column: cells.column + 1, row: cells.row + 1 + index, columns: cells.textColumns)
            }
        }
        if let row = grid.hintRow {
            let columns = Int(bounds.width / SampleText.cellSize.width)
            Self.draw(
                [.init(text: Self.hintText(columns: columns), tone: .folder)], column: 0, row: row, columns: columns)
        }
    }

    // Only whole hints, so a narrow panel never cuts one short.
    static func hintText(columns: Int) -> String {
        hints.dropFirst().reduce(" \(hints[0])") { text, hint in
            let longer = "\(text) | \(hint)"
            return longer.count <= columns ? longer : text
        }
    }

    private func lines(of panel: LazygitGrid.Panel, in cells: LazygitGrid.Cells) -> [SampleText.Line] {
        switch panel {
        case .status: Self.status
        case .files:
            fileLines.map { line in
                switch line {
                case .folder(let name): [.init(text: " ▼ \(name)")]
                case .file: []
                }
            }
        case .branches: Self.branches
        case .commits: Self.commits
        case .diff: files.indices.contains(selection) ? files[selection].diff(rows: cells.textRows) : []
        }
    }

    // The terminal's box characters join in the middle of their cells.
    private func drawBorder(of panel: LazygitGrid.Panel, in cells: LazygitGrid.Cells) {
        let cell = SampleText.cellSize
        let isActive = panel == .files
        let theme = Theme.current
        let title = Self.title(of: panel)
        let count = isActive ? "\(selection + 1) of \(files.count)" : ""
        let frame = NSRect(
            x: (CGFloat(cells.column) + 0.5) * cell.width, y: (CGFloat(cells.row) + 0.5) * cell.height,
            width: CGFloat(cells.columns - 1) * cell.width, height: CGFloat(cells.rows - 1) * cell.height)
        let titleColumn = cells.column + Self.listColumn
        let countColumn = cells.column + cells.columns - Self.listColumn - count.count
        NSGraphicsContext.saveGraphicsState()
        let gaps = NSBezierPath(rect: bounds)
        gaps.windingRule = .evenOdd
        for (column, row, text) in [
            (titleColumn, cells.row, title), (countColumn, cells.row + cells.rows - 1, count),
        ] where !text.isEmpty {
            gaps.appendRect(
                NSRect(
                    x: CGFloat(column) * cell.width, y: CGFloat(row) * cell.height,
                    width: CGFloat(min(text.count, cells.columns - Self.listColumn * 2)) * cell.width,
                    height: cell.height))
        }
        gaps.addClip()
        let border = NSBezierPath(
            roundedRect: frame, xRadius: ChromeMetrics.Radius.control, yRadius: ChromeMetrics.Radius.control)
        border.lineWidth = ChromeMetrics.Border.width
        (isActive ? theme.terminal.ansi[2].nsColor : theme.chrome.ink(.faint)).setStroke()
        border.stroke()
        NSGraphicsContext.restoreGraphicsState()
        let tone: SampleText.Tone = isActive ? .success : .normal
        let room = cells.columns - Self.listColumn * 2
        Self.draw([.init(text: title, tone: tone)], column: titleColumn, row: cells.row, columns: room)
        Self.draw(
            [.init(text: count, tone: tone)], column: countColumn, row: cells.row + cells.rows - 1, columns: room)
    }

    private static func title(of panel: LazygitGrid.Panel) -> String {
        switch panel {
        case .status: "[1] Status"
        case .files: "[2] Files"
        case .branches: "[3] Local branches"
        case .commits: "[4] Commits"
        case .diff: "Unstaged changes"
        }
    }

    // Each span starts on its own cell, so a character from a fallback font never shifts the ones after it.
    static func draw(_ line: SampleText.Line, column: Int, row: Int, columns: Int) {
        let cell = SampleText.cellSize
        var column = column
        var room = columns
        for span in line where room > 0 {
            let text = String(span.text.prefix(room))
            SampleText.styled(.init(text: text, tone: span.tone)).draw(
                at: NSPoint(x: CGFloat(column) * cell.width, y: CGFloat(row) * cell.height))
            column += text.count
            room -= text.count
        }
    }

    // A click selects without taking the keyboard, and a minimized lazygit is no stop.
    override var acceptsFirstResponder: Bool { isOpen && window != nil && NSApp.currentEvent?.type != .leftMouseDown }

    private var hasKeyboard = false { didSet { showFocus() } }

    private func showFocus() {
        for row in rows { row.setKeyboardFocus(hasKeyboard && row.isSelected) }
    }

    override func becomeFirstResponder() -> Bool {
        hasKeyboard = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        hasKeyboard = false
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        let delta: Int
        switch KeyboardFocus.key(for: event) {
        case .up: delta = -1
        case .down: delta = 1
        default: return super.keyDown(with: event)
        }
        if let next = KeyboardFocus.step(from: selection, delta: delta, count: files.count) { onSelect?(next) }
    }
}
