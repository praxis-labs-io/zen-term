import AppKit

final class CommandExample: NSView, ThemeReapplying {
    private typealias Space = ChromeMetrics.Spacing
    private var demo = CollaborationDemo()
    private let prompt = CommandPrompt()
    private let server = SampleText([])
    private let agents = CollaborationDemo.Job.Program.allCases.map { _ in SidebarAgentRow(onActivate: {}) }
    private let lead: NSView
    private let log: NSView
    private let health: NSView
    private let roster: NSView
    private let report: NSView
    private var tour: SampleTour?
    private var paused = false
    private lazy var visibility = SampleVisibility(of: self) { [weak self] visible in
        self?.tour?.hold(.hidden, !visible)
    }

    // Expose three lines above Claude, keep room for the request, history, command, result and prompt.
    private var reveal: CGFloat {
        ChromeMetrics.Height.xs + Space.s8 + Space.s10 + 3 * SampleText.cellSize.height + Space.s8
    }
    private var leadHeight: CGFloat {
        Space.s12 + ChromeMetrics.Height.xs + Space.s10 + 5 * SampleText.cellSize.height + Space.s10 + Space.s10
    }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: reveal + leadHeight)
    }

    func reapplyTheme() {
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    init(_ lifetime: ShowcaseLifetime) {
        let header = PaneHeader(
            content: .init(process: .forAgent("Claude Code"), name: "claude", path: "~/Dev/folio"),
            controls: [], onControl: { _ in })
        lead = SampleFrame([header, prompt], focused: true)
        log = Self.shell(server)
        health = Self.shell(
            SampleText([
                SampleTerminal.command("curl localhost:3000/health"),
                [.init(text: #"{"status": "healthy"}"#, tone: .place)],
            ]))
        roster = SampleFrame(agents)
        report = Self.shell(
            SampleText([
                SampleTerminal.command("Test a timeout"),
                [.init(text: "✓ ", tone: .success), .init(text: "200  Healthy")],
                [.init(text: "✓ ", tone: .success), .init(text: "504  Timeout")],
            ]), program: "pi", name: "qa")
        super.init(frame: .zero)
        setContentCompressionResistancePriority(.required, for: .vertical)
        setContentHuggingPriority(.required, for: .vertical)
        for view in [log, health, report, roster, lead] {
            view.translatesAutoresizingMaskIntoConstraints = true
            view.wantsLayer = true
            addSubview(view)
            if view != lead {
                view.alphaValue = 0
                view.setAccessibilityHidden(true)
            }
        }
        for part in [header, prompt] { part.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: lead.leadingAnchor, constant: Space.s16),
            header.trailingAnchor.constraint(equalTo: lead.trailingAnchor, constant: -Space.s16),
            header.topAnchor.constraint(equalTo: lead.topAnchor, constant: Space.s12),
            prompt.topAnchor.constraint(equalTo: header.bottomAnchor, constant: Space.s10),
            prompt.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            prompt.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            prompt.bottomAnchor.constraint(equalTo: lead.bottomAnchor, constant: -Space.s10),
        ])
        var top = roster.topAnchor
        for agent in agents {
            agent.isShown = true
            agent.wantsLayer = true
            agent.isHidden = true
            agent.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                agent.leadingAnchor.constraint(equalTo: roster.leadingAnchor, constant: Space.s6),
                agent.trailingAnchor.constraint(equalTo: roster.trailingAnchor, constant: -Space.s6),
                agent.topAnchor.constraint(equalTo: top, constant: agent == agents.first ? Space.s6 : 0),
            ])
            top = agent.bottomAnchor
        }
        let tour = SampleTour(
            clock: lifetime.clock, every: { [weak self] in self?.demo.delay },
            advance: { [weak self] in self?.advance() })
        self.tour = tour
        tour.onHold = { [weak self] held in self?.pause(held) }
        _ = SampleInput(tour, in: [self], lifetime: lifetime)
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
            self?.pause(true)
            self?.tour = nil
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private static func shell(_ body: SampleText, program: String = "zsh", name: String = "zsh") -> NSView {
        let header = PaneHeader(
            content: .init(process: .forProgram(program), name: name, path: "~/Dev/folio"),
            controls: [], onControl: { _ in })
        let shell = SampleFrame([header, body])
        header.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: shell.leadingAnchor, constant: Space.s12),
            header.trailingAnchor.constraint(equalTo: shell.trailingAnchor, constant: -Space.s12),
            header.topAnchor.constraint(equalTo: shell.topAnchor, constant: Space.s8),
            body.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            body.topAnchor.constraint(equalTo: header.bottomAnchor, constant: Space.s10),
        ])
        return shell
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        visibility.attach()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        visibility.refresh()
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        guard width > 0 else { return }
        let wingWidth = (width - Space.s8) / 2
        let leadWidth = min(CommandPrompt.preferredWidth + Space.s16 * 2, width - Space.s16 * 2)
        let wingHeight = reveal + Space.s12 + ChromeMetrics.Height.xs + Space.s10
        let wing = NSRect(x: 0, y: 0, width: wingWidth, height: wingHeight)
        log.frame = wing
        report.frame = wing
        health.frame = wing.offsetBy(dx: width - wingWidth, dy: 0)
        lead.frame = NSRect(x: (width - leadWidth) / 2, y: reveal, width: leadWidth, height: leadHeight)
        roster.frame = health.frame
        visibility.refresh()
    }

    @objc private func motionChanged() {
        tour?.refreshMotion()
        if Motion.isReduceMotionEnabled() {
            demo.finish()
            render()
        }
    }

    private func advance() {
        demo.advance()
        render()
    }

    private func render() {
        prompt.show(demo)
        if demo.step == .finished { prompt.blink(!paused) }
        if demo.step.instruction != nil && !demo.command.isEmpty { return }
        if demo.showsServer {
            var output = [SampleTerminal.command("pnpm dev")]
            if demo.reached(.starting) { output.append([.init(text: "Starting API…", tone: .subtle)]) }
            if demo.reached(.ready) {
                output.append([.init(text: "✓ Ready ", tone: .success), .init(text: "localhost:3000")])
            }
            if demo.reached(.loaded) { output.append([.init(text: "GET /health 200", tone: .success)]) }
            if demo.reached(.checked) { output.append([.init(text: "GET / 200", tone: .success)]) }
            if demo.reached(.testing) { output.append([.init(text: "GET / 504", tone: .pending)]) }
            server.lines = Array(output.suffix(3))
        }
        showJobs()
        present(animated: !Motion.isReduceMotionEnabled())
    }

    private func pause(_ held: Bool) {
        paused = held
        prompt.blink(!held && demo.step == .finished)
        showJobs()
        guard held else { return }
        present(animated: false)
        for layer in ([log, health, report, roster] + agents).compactMap(\.layer) {
            Motion.cancel(layer, keyPath: "opacity")
            Motion.cancel(layer, keyPath: "transform.translation")
        }
    }

    private func showJobs() {
        for (index, job) in demo.jobs.enumerated() {
            let agent = agents[index]
            let state: AttentionTone = job.done ? .done : paused ? .idle : .working
            agent.render(
                .init(
                    id: SurfaceID(raw: index + 1), state: state, summary: job.summary, detail: "", message: nil,
                    role: job.program == .codex ? .process : .helper, process: .forProgram(job.program.rawValue)))
            guard agent.isHidden else { continue }
            agent.isHidden = false
            if !paused && index != 0 && !Motion.isReduceMotionEnabled() {
                Motion.slideFade(agent, appearing: true, from: CGVector(dx: 0, dy: -Space.s12))
            }
        }
    }

    private func present(animated: Bool) {
        if demo.showsServer { reveal(log, animated: animated) }
        if demo.showsPreview { reveal(health, animated: animated) }
        if demo.showsHelper { reveal(roster, replacing: health, animated: animated) }
        if demo.showsReport { reveal(report, replacing: log, animated: animated) }
    }

    // Each rear slot holds one transcript. Retire it before the replacement starts moving in.
    private func reveal(_ view: NSView, replacing old: NSView? = nil, animated: Bool) {
        guard view.alphaValue == 0 else { return }
        if let old, old.alphaValue != 0 {
            old.setAccessibilityHidden(true)
            old.alphaValue = 0
            if animated {
                Motion.slideFade(old, appearing: false, from: offset(old), duration: Motion.fadeDuration) {
                    [weak self, weak view] in
                    guard let self, tour != nil, let view else { return }
                    reveal(view, animated: !paused)
                }
                return
            }
        }
        view.setAccessibilityHidden(false)
        view.alphaValue = 1
        if animated {
            Motion.slideFade(
                view, appearing: true, from: offset(view),
                duration: view == log || view == health ? Motion.Sample.cue : Motion.Sample.cue - Motion.fadeDuration)
        }
    }

    private func offset(_ view: NSView) -> CGVector {
        // Stay inside the gap between the two slots, even while the leading shell fades away.
        CGVector(dx: view.frame.midX < bounds.midX ? Space.s8 : -Space.s8, dy: (bounds.midY - view.frame.midY) / 2)
    }
}
