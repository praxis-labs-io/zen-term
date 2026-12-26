import AppKit

// One visit of the agents step: the views over its fixture, and what is scheduled for them.
final class AgentsExample {
    let stage: SampleStage
    private(set) lazy var notice = makeNotice()

    private let clock: MainClock
    private let players: (parent: SampleSessionPlayer, helper: SampleSessionPlayer)
    private let read: () -> AgentsDemo
    private let write: ((inout AgentsDemo) -> Void) -> Void
    private var layout: AgentsLayout?
    private var transcripts: (parent: SampleTranscript?, helper: SampleTranscript?)
    private var shownParent: Int?
    private var shownHelper: Int?
    private var isNoticeShown = false
    private var cancelFloat: MainClock.Cancel?
    private var cancelNotice: MainClock.Cancel?
    private var cancelReplay: MainClock.Cancel?
    private var isInSight = true
    private(set) lazy var tour = SampleTour(
        clock: clock, every: { [weak self] in self?.nextMove }, advance: { [weak self] in self?.advance() })

    private var demo: AgentsDemo { read() }
    private var nextMove: TimeInterval? { demo.isNoticeDismissed ? nil : demo.beat?.delay }

    init(
        clock: MainClock, read: @escaping () -> AgentsDemo, write: @escaping ((inout AgentsDemo) -> Void) -> Void
    ) {
        self.clock = clock
        self.read = read
        self.write = write
        players = (SampleSessionPlayer(clock: clock), SampleSessionPlayer(clock: clock))
        stage = SampleStage(sidebar: Self.sidebar(read()), selection: read().selection)
    }

    private static let noticeInset = ChromeMetrics.Spacing.s12
    private static let noticeOffset = CGVector(dx: ChromeMetrics.Spacing.s24, dy: 0)
    private var noticeClearance: CGFloat { Self.noticeInset + notice.fittingSize.height }

    var focusStops: [NSView] { [stage.sidebar, stage.tabs] + notice.actionStops }

    func start() {
        stage.sidebar.onSelect = { [weak self] in self?.select($0) }
        stage.tabs.onSelect = { [weak self] tab in
            guard let self else { return }
            select(demo.tabs[tab])
        }
        stage.addSubview(notice)
        NSLayoutConstraint.activate([
            notice.topAnchor.constraint(equalTo: stage.deck.topAnchor, constant: Self.noticeInset),
            notice.trailingAnchor.constraint(equalTo: stage.deck.trailingAnchor, constant: -Self.noticeInset),
        ])
        stage.onVisibilityChange = { [weak self] in
            self?.isInSight = $0
            self?.scheduleReplay()
        }
        tour.target = { [weak self] in
            guard let self, !noticeHasKeyboard else { return nil }
            switch demo.beat {
            case .inspect: return stage.sidebar.target(1)
            case .report: return stage.sidebar.target(0)
            case .visit: return notice.actionStops.last
            default: return nil
            }
        }
        if Motion.isReduceMotionEnabled() { write { $0.settle() } }
        stage.onReducedMotion = { [weak self] in
            guard let self else { return }
            write { $0.settle() }
            tour.cancel()
            show(from: nil)
        }
        stage.assemble([render(from: nil)])
        stage.pause(tour)
        syncNotice(after: 0)
        scheduleReplay()
        tour.start(after: nextMove)
    }

    func stop() {
        tour.cancel()
        stage.onVisibilityChange = nil
        for cancel in [cancelFloat, cancelNotice, cancelReplay] { cancel?() }
        (cancelFloat, cancelNotice, cancelReplay) = (nil, nil, nil)
        players.parent.stop()
        players.helper.stop()
        stage.settle()
    }

    private func select(_ index: Int) {
        let edge = edge(to: index)
        write { $0.select(index) }
        tour.interact()
        show(from: edge)
    }

    // A move the person did not make never takes the keyboard from them.
    private func advance() {
        guard !noticeHasKeyboard else { return }
        if demo.beat == .delegate && demo.conversations[0].session.remaining > 0 { return }
        if demo.beat == .report && demo.conversations[1].session.remaining > 0 { return }
        let edge = demo.beat == .visit ? edge(to: demo.waiting) : nil
        let reporting = demo.beat == .report
        write {
            $0.advance()
            if reporting {
                $0.conversations[0].session = SampleSession(
                    $0.conversations[0].session.terminals,
                    steps: [
                        .init(delay: 0.45, action: .add(.reply("Pi confirmed the third miss sends one alert."))),
                        .init(delay: 0.6, action: .add(.working("Checking staging against the API spec…"))),
                    ])
            }
        }
        if reporting {
            players.parent.follow(demo.conversations[0].session)
        }
        show(from: edge)
    }

    private func dismissNotice() {
        write { $0.dismissNotice() }
        tour.interact()
        syncNotice(after: 0)
        scheduleReplay()
    }

    // Waits while the example is out of sight, and takes its full time once it is back.
    private func scheduleReplay() {
        cancelReplay?()
        cancelReplay = nil
        guard isInSight, demo.isNoticeDismissed else { return }
        cancelReplay = clock.schedule(after: Motion.AgentSample.noticeReplay) { [weak self] in
            guard let self else { return }
            write { $0.replayNotice() }
            syncNotice(after: 0)
            tour.restart()
        }
    }

    private func edge(to index: Int) -> WindowController.SlideEdge? {
        let tab = demo.tabs.firstIndex(of: demo.parent(of: index)) ?? 0
        guard tab != demo.tab else { return nil }
        return tab > demo.tab ? .fromRight : .fromLeft
    }

    private func show(from edge: WindowController.SlideEdge?) {
        if !demo.isNoticeDismissed { scheduleReplay() }
        _ = render(from: edge)
        syncNotice(after: edge == nil || Motion.isReduceMotionEnabled() ? 0 : Motion.pageSlideDuration)
    }

    @discardableResult
    private func render(from edge: WindowController.SlideEdge?) -> PanelHostView {
        cancelFloat?()
        cancelFloat = nil
        for index in demo.conversations.indices {
            stage.sidebar.update(Self.item(demo, at: index))
        }
        stage.sidebar.selection = demo.selection
        stage.tabs.render(
            demo.tabs.map { parent in
                SampleTabStrip.Tab(
                    title: demo.conversations[parent].tabTitle, process: demo.conversations[parent].header.process,
                    indicator: TabChip.Indicator(demo.tones(of: parent)))
            }, selection: demo.tab)
        guard shownParent != demo.parent else { return showHelper(delayed: false) }
        leaveHelper()
        stage.settle()
        shownParent = demo.parent
        let transcript = play(demo.parent, on: players.parent) { [weak self] in self?.transcripts.helper }
        transcripts.parent = transcript
        let pane = SamplePane.make(demo.conversations[demo.parent].header, content: transcript, isFocused: true)
        let next = AgentsLayout(pane, clearance: noticeClearance)
        let parent = demo.parent
        next.onPressBehindFloat = { [weak self] in self?.select(parent) }
        layout = next
        stage.deck.show(next, from: edge)
        _ = showHelper(delayed: edge != nil)
        return pane
    }

    // Opens or minimizes the float to match the selection. A helper on another tab waits for its parent to arrive.
    @discardableResult
    private func showHelper(delayed: Bool) -> PanelHostView {
        guard let layout else { preconditionFailure("No parent pane to float over") }
        guard shownHelper != demo.helper else { return layout.pane }
        minimizeHelper()
        guard let helper = demo.helper else { return layout.pane }
        if delayed, !Motion.isReduceMotionEnabled() {
            cancelFloat = clock.schedule(after: Motion.pageSlideDuration) { [weak self] in
                self?.openHelper(helper, animated: true)
            }
        } else {
            openHelper(helper, animated: stage.window != nil)
        }
        return layout.pane
    }

    private func openHelper(_ index: Int, animated: Bool) {
        guard let layout else { return }
        shownHelper = index
        let transcript = play(index, on: players.helper) { [weak self] in self?.transcripts.parent }
        transcripts.helper = transcript
        transcripts.parent?.isFocused = false
        let parent = demo.parent
        let header = PaneHeader(
            content: demo.conversations[index].header, controls: [.minimize], showsShortcuts: false
        ) { [weak self] _ in
            self?.select(parent)
        }
        let float = SurfaceFloatOverlay(
            content: transcript, widthFraction: ChromeMetrics.AgentSample.floatWidthShare,
            heightFraction: ChromeMetrics.AgentSample.floatHeightShare, contentInset: ChromeMetrics.Spacing.s10,
            cornerRadius: ChromeMetrics.Radius.surface, header: header, isolatesLightShadow: true
        ) { [weak self] in self?.select(parent) }
        layout.open(float, from: animated ? home : nil)
    }

    // A float belongs to its parent's tab, so it stays on the layout that slides out.
    private func leaveHelper() {
        shownHelper = nil
        players.helper.stop()
        transcripts.helper = nil
    }

    private func minimizeHelper() {
        guard shownHelper != nil else { return }
        leaveHelper()
        transcripts.parent?.isFocused = true
        layout?.close(to: home)
    }

    private var home: FloatHome? {
        stage.sidebar.target(1).map { FloatHome(view: $0, edge: .trailing) }
    }

    // Each step restarts the other pane's cursor too, so the two stay in opposite phase.
    private func play(
        _ index: Int, on player: SampleSessionPlayer, beside other: @escaping () -> SampleTranscript?
    ) -> SampleTranscript {
        let transcripts = player.play(demo.conversations[index].session) { [weak self] session in
            self?.write { $0.conversations[index].session = session }
            other()?.refreshBlink()
        }
        return transcripts[0]
    }

    // No chord reaches the example, so its Switch names none.
    private func makeNotice() -> ToastView {
        let waiting = demo.conversations[demo.waiting]
        let toast = ToastView(
            content: AttentionToasts.waitingCardToast(
                title: waiting.title, titleTail: nil,
                message: "\(waiting.header.name) needs approval to replace the staging build."),
            actions: AttentionToasts.attentionCardActions(
                shortcut: { "" },
                dismiss: { [weak self] in self?.answerNotice { $0.dismissNotice() } },
                open: { [weak self] in self?.answerNotice { $0.select($0.demo.waiting) } }))
        toast.isHidden = true
        for button in toast.actionStops { button.isKeyboardFocusable = true }
        return toast
    }

    private var noticeHasKeyboard: Bool {
        tour.usesKeyboard && notice.actionStops.contains { KeyboardFocus.isFocused($0, in: stage.window) }
    }

    // The notice goes away under the answer that was given, so the keyboard moves off it first. A click leaves it
    // nowhere, or the sidebar would hold the focus the person never put there.
    private func answerNotice(_ answer: (AgentsExample) -> Void) {
        if noticeHasKeyboard {
            let isTyped = NSApp.currentEvent?.type == .keyDown
            stage.window?.makeFirstResponder(isTyped ? stage.sidebar : nil)
        }
        answer(self)
    }

    private func syncNotice(after delay: TimeInterval) {
        cancelNotice?()
        cancelNotice = nil
        guard demo.showsNotice else { return hideNotice() }
        guard !isNoticeShown else { return }
        guard delay > 0, !Motion.isReduceMotionEnabled() else { return showNotice() }
        cancelNotice = clock.schedule(after: delay) { [weak self] in self?.showNotice() }
    }

    private func showNotice() {
        isNoticeShown = true
        for button in notice.actionStops { button.isEnabled = true }
        notice.isHidden = false
        Motion.slideFade(notice, appearing: true, from: Self.noticeOffset)
    }

    // Its answers leave the Tab order as it starts to fade, not when it is gone.
    private func hideNotice() {
        guard isNoticeShown else { return }
        isNoticeShown = false
        for button in notice.actionStops { button.isEnabled = false }
        Motion.slideFade(notice, appearing: false, from: Self.noticeOffset, duration: Motion.fadeDuration) {
            [weak self] in
            guard let self, !isNoticeShown else { return }
            notice.isHidden = true
        }
    }

    private static func item(_ demo: AgentsDemo, at index: Int) -> SidebarAgentItem {
        let conversation = demo.conversations[index]
        return SidebarAgentItem(
            id: SurfaceID(raw: index), state: conversation.state, summary: conversation.title,
            detail: conversation.project, message: nil, role: conversation.parent == nil ? .agent : .helper,
            level: conversation.parent == nil ? 0 : 1, process: conversation.header.process)
    }

    private static func sidebar(_ demo: AgentsDemo) -> [SampleSidebar.Section] {
        let rows = demo.conversations.indices.map { SampleSidebar.Row.agent(item(demo, at: $0)) }
        return [SampleSidebar.Section(title: "Agents", rows: .plain(rows))]
    }
}
