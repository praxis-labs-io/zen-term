import AppKit
import ZenTermCore

final class CommandPrompt: NSView, ThemeReapplying {
    static var preferredWidth: CGFloat {
        let commands = CollaborationDemo.Step.allCases.compactMap(\.instruction)
        let cells = CollaborationDemo.prompt.count + (commands.map(\.count).max() ?? 0) + 1
        return ceil(CGFloat(cells) * SampleText.cellSize.width) + SampleText.inset * 2
    }

    private let request = SampleRequest("Check the API change for release.")
    private let output = SampleText([])
    private let cursor = SampleCursor(isFocused: true)
    private var demo = CollaborationDemo()
    private var lastWidth: CGFloat = 0

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        for part in [request, output, cursor] {
            addSubview(part)
            part.translatesAutoresizingMaskIntoConstraints = true
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ demo: CollaborationDemo) {
        self.demo = demo
        refresh()
    }

    func blink(_ enabled: Bool) {
        cursor.blink(enabled && GeneralConfig.current.cursorBlink && !Motion.isReduceMotionEnabled())
    }

    func reapplyTheme() { refresh() }

    override func layout() {
        super.layout()
        if lastWidth != bounds.width { refresh() }
    }

    private func refresh() {
        let cell = SampleText.cellSize
        guard bounds.width > cell.width else { return }
        lastWidth = bounds.width
        let columns = max(1, Int((bounds.width - 2 * SampleText.inset) / cell.width))
        let head = ceil(request.fittingSize.width / bounds.width) * cell.height
        request.frame = NSRect(x: 0, y: 0, width: bounds.width, height: head)
        var lines: [SampleText.Line] = []
        if let history = demo.history { lines.append([.init(text: history, tone: .subtle)]) }
        let input = demo.inputRows(columns: columns)
        for row in input { lines.append([.init(text: row, tone: .prompt)]) }
        if demo.step == .finished {
            lines.append([.init(text: "● API returned 200. Timeout: 504.")])
            lines.append([.init(text: CollaborationDemo.prompt, tone: .prompt)])
        }
        if lines.count > 4, demo.history != nil { lines.removeFirst() }
        output.lines = lines
        output.frame = NSRect(
            x: 0, y: head + ChromeMetrics.Spacing.s10, width: bounds.width, height: cell.height * CGFloat(lines.count))
        cursor.isHidden = demo.step != .request && demo.step != .finished && demo.step.instruction == nil
        let column = demo.step == .finished ? CollaborationDemo.prompt.count : input.last?.count ?? 0
        cursor.frame = NSRect(
            origin: NSPoint(
                x: SampleText.inset + CGFloat(column) * cell.width,
                y: output.frame.maxY - cell.height), size: cell)
    }
}
