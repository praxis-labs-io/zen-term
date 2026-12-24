import AppKit

final class CommandExample: NSView {
    private typealias Space = ChromeMetrics.Spacing
    private var demo = CollaborationDemo()
    private let claude = SampleText([])
    private let server = SampleText([])
    private let cursor = SampleCursor(isFocused: true)
    private let helper = SidebarAgentRow(onActivate: {})
    private let preview = FolioCardPreview()
    private let terminals: SampleLayout
    private let workspace: PagePair
    private let footer: NSLayoutConstraint
    private var tour: SampleTour?
    private lazy var visibility = SampleVisibility(of: self) { [weak self] visible in
        self?.tour?.hold(.hidden, !visible)
    }
    private var area: NSTrackingArea?

    init(_ lifetime: ShowcaseLifetime) {
        let conversation = SamplePane.make(
            .init(process: .forAgent("Claude Code"), name: "claude", path: "~/Dev/folio"),
            content: Self.inset(claude), isFocused: true)
        let process = SamplePane.make(
            .init(process: .forProgram("pnpm"), name: "pnpm dev"), content: Self.inset(server))
        terminals = SampleLayout(conversation, second: process, stacked: true)
        let header = PaneHeader(
            content: .init(process: .web, name: "localhost:3000"), controls: [], onControl: { _ in })
        let drawer = PanelHostView(
            content: preview, header: header, fillsContent: true, edgeToEdge: true, onFocusRequest: {})
        workspace = PagePair(terminals, drawer, layout: .card)
        let glass = SampleFrame([workspace, helper])
        let gap = ChromeMetrics.windowGutter
        footer = workspace.bottomAnchor.constraint(equalTo: glass.bottomAnchor, constant: -gap)
        super.init(frame: .zero)
        addSubview(glass)
        claude.addSubview(cursor)
        cursor.isHidden = true
        helper.isHidden = true
        helper.wantsLayer = true
        helper.translatesAutoresizingMaskIntoConstraints = false
        workspace.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.heightAnchor.constraint(
                equalToConstant: ChromeMetrics.Sample.minHeight / 2 + SidebarAgentRow.height + gap * 3),
            workspace.leadingAnchor.constraint(equalTo: glass.leadingAnchor, constant: gap),
            workspace.trailingAnchor.constraint(equalTo: glass.trailingAnchor, constant: -gap),
            workspace.topAnchor.constraint(equalTo: glass.topAnchor, constant: gap),
            footer,
            cursor.bottomAnchor.constraint(equalTo: claude.bottomAnchor),
            cursor.leadingAnchor.constraint(
                equalTo: claude.leadingAnchor, constant: SampleText.inset + SampleText.cellSize.width * 2),
            helper.leadingAnchor.constraint(equalTo: workspace.leadingAnchor),
            helper.trailingAnchor.constraint(equalTo: workspace.trailingAnchor),
            helper.bottomAnchor.constraint(equalTo: glass.bottomAnchor, constant: -gap),
        ])
        let tour = SampleTour(
            clock: lifetime.clock, every: { [weak self] in self?.demo.delay },
            advance: { [weak self] in self?.advance() })
        self.tour = tour
        NotificationCenter.default.addObserver(
            self, selector: #selector(motionChanged), name: .configDidChange, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(motionChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        if Motion.isReduceMotionEnabled() { demo.finish() }
        render()
        tour.start(after: demo.delay)
        lifetime.onCancel { [weak self] in
            tour.cancel()
            self?.cursor.blink(false)
            self?.workspace.settle()
            self?.terminals.settle()
            self?.preview.stop()
            self?.tour = nil
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        visibility.attach()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        visibility.refresh()
        if let area { removeTrackingArea(area) }
        let area = NSTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        self.area = area
        addTrackingArea(area)
        if let window {
            tour?.hold(.pointer, visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)))
        }
    }

    override func mouseEntered(with event: NSEvent) { tour?.hold(.pointer, true) }
    override func mouseExited(with event: NSEvent) { tour?.hold(.pointer, false) }

    @objc private func motionChanged() {
        tour?.refreshMotion()
        if Motion.isReduceMotionEnabled() {
            workspace.settle()
            terminals.settle()
            demo.finish()
            render()
        }
    }

    private func advance() {
        demo.advance()
        render()
    }

    private func render() {
        var lines: [SampleText.Line] = []
        if !demo.showsPreview {
            lines = [[.init(text: "❯ Start the dev server. Open Folio here and have Pi test it.", tone: .strong)]]
        }
        if let command = demo.command {
            if !lines.isEmpty { lines.append([]) }
            // Keep both dashes with the option name when the drawer narrows Claude's pane.
            let display = command.replacingOccurrences(of: "--", with: "-\u{2060}-\u{2060}")
            lines.append([.init(text: display, tone: .prompt)])
        } else if demo.testsPassed {
            lines = [
                [
                    .init(
                        text: demo.step == .finished
                            ? "● Folio is open. All 19 tests passed." : "Reading Pi’s report…",
                        tone: demo.step == .finished ? .normal : .subtle)
                ]
            ]
        }
        cursor.isHidden = demo.step != .finished
        if !cursor.isHidden { lines.append([.init(text: "❯ ", tone: .prompt)]) }
        cursor.blink(!cursor.isHidden && GeneralConfig.current.cursorBlink && !Motion.isReduceMotionEnabled())
        Self.show(lines, in: claude)
        if demo.showsServer {
            var output: [SampleText.Line] = [[.init(text: "❯ pnpm dev")]]
            output.append([.init(text: "Starting Folio…", tone: .subtle)])
            if demo.step != .server {
                output.append([.init(text: "✓ Ready", tone: .success), .init(text: "  localhost:3000")])
            }
            if demo.showsPreview { output.append([.init(text: "GET / 200", tone: .success)]) }
            Self.show(output, in: server)
            terminals.expand()
        }
        if demo.showsPreview { workspace.open(animated: true) }
        guard demo.showsHelper else { return }
        footer.constant = -ChromeMetrics.Height.control - ChromeMetrics.windowGutter - ChromeMetrics.panelGap
        helper.isHidden = false
        helper.render(
            .init(
                id: SurfaceID(raw: 1), state: demo.testsPassed ? .done : .working,
                summary: demo.testsPassed ? "Pi · tests · 19 passed" : "Pi · tests · Running pnpm test…", detail: "",
                message: nil, role: .helper, process: .forAgent("Pi")))
    }

    private static func inset(_ content: NSView) -> NSView {
        let view = NSView()
        view.addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        content.wantsLayer = true
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Space.s10),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Space.s10),
            content.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        return view
    }

    private static func show(_ lines: [SampleText.Line], in text: SampleText) {
        guard text.lines != lines else { return }
        if let layer = text.layer { Motion.crossfade(layer) }
        text.lines = lines
    }
}
