import AppKit

final class ToolsScreen: NSObject, OnboardingScreen {
    private(set) var demo = ToolsDemo()
    private weak var stage: ToolsStage?
    private weak var selector: SegmentedControl?
    private weak var heading: ToolsHeading?
    private var returningFromDock = false
    private var conversation: SampleTranscript?
    private var scratch: SampleTranscript?
    private var scratchPlayer: SampleSessionPlayer?
    private var tour: SampleTour?
    private var cancelOpening: MainClock.Cancel?
    private var isSyncingSelector = false

    func mount(_ context: OnboardingScreenContext) -> ShowcaseWindow.Composition {
        let clock = context.lifetime.clock
        let player = SampleSessionPlayer(clock: clock)
        let scratchPlayer = SampleSessionPlayer(clock: clock)
        self.scratchPlayer = scratchPlayer
        let transcript = player.play(demo.conversation) { [weak self] in
            self?.demo.conversation = $0
            self?.played()
        }[0]
        conversation = transcript
        let stage = ToolsStage(
            conversation: transcript, makeScratch: { [weak self] in self?.playScratch() ?? NSView() },
            onAction: { [weak self] in self?.handle($0) })
        self.stage = stage
        let selector = SegmentedControl(
            options: ToolsDemo.Choice.allCases.map(\.title), notifiesOnReselect: true
        ) { [weak self] in self?.choose(ToolsDemo.Choice.allCases[$0]) }
        self.selector = selector
        syncSelector()
        let heading = ToolsHeading(demo.choice)
        self.heading = heading
        let page = SamplePage(heading: heading, example: stage, selector: selector)
        let tour = SampleTour(
            clock: clock, every: { [weak self] in self?.nextDelay },
            advance: { [weak self] in self?.advance() })
        tour.target = { [weak self, weak stage] in
            guard let self else { return nil }
            return stage?.target(nextChoice)
        }
        tour.pressesTarget = { [weak self] in self?.nextChoice == .dock }
        self.tour = tour
        page.pause(tour)
        let center = NotificationCenter.default
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(settingsChanged), name: .configDidChange, object: nil)
        workspaceCenter.addObserver(
            self, selector: #selector(settingsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        stage.render(demo)
        stage.assemble()
        if Motion.isReduceMotionEnabled() {
            open()
        } else {
            let opening = SampleTour(
                clock: clock, every: { [weak self] in self?.cancelOpening == nil ? nil : Motion.Sample.arrival },
                advance: { [weak self] in self?.open() })
            tour.onHold = { [weak opening] held in opening?.hold(.interaction, held) }
            opening.target = { [weak stage, weak self] in stage?.target(self?.demo.choice ?? .lazygit) }
            opening.start(after: Motion.Sample.arrival)
            cancelOpening = { opening.cancel() }
        }
        tour.start(after: nextDelay.map { Motion.Sample.arrival + $0 })
        _ = SampleInput(tour, in: [stage, selector], lifetime: context.lifetime)
        context.lifetime.onCancel { [self] in
            tour.cancel()
            self.tour = nil
            center.removeObserver(self)
            workspaceCenter.removeObserver(self)
            cancelOpening?()
            cancelOpening = nil
            stage.settle()
            player.stop()
            scratchPlayer.stop()
            conversation = nil
            scratch = nil
            self.scratchPlayer = nil
        }
        return ShowcaseWindow.Composition(content: page, scrolls: true, focusStops: stage.focusStops + [selector])
    }

    private var nextChoice: ToolsDemo.Choice {
        if demo.isMinimized, demo.choice == .scratch {
            return demo.running.contains(.scratch) ? .scratch : .lazygit
        }
        return switch demo.choice {
        case .lazygit, .dock: .scratch
        case .scratch: returningFromDock ? .lazygit : .dock
        }
    }

    private var nextDelay: TimeInterval? {
        if nextChoice == .dock, demo.scratch.nextDelay != nil { return nil }
        if demo.closed.contains(nextChoice == .lazygit ? .lazygit : .scratch) { return nil }
        return Motion.Sample.interval
    }

    private func advance() {
        let choice = nextChoice
        returningFromDock = demo.choice == .dock
        switch choice {
        case .scratch: apply(.toggle(.scratch))
        case .dock: apply(.dock)
        case .lazygit: apply(.toggle(.lazygit))
        }
    }

    @objc private func settingsChanged() {
        tour?.refreshMotion()
        guard Motion.isReduceMotionEnabled() else { return }
        if cancelOpening != nil { open() }
        stage?.settle()
    }

    private func open() {
        cancelOpening?()
        cancelOpening = nil
        demo.markRunning()
        show()
    }

    private func choose(_ choice: ToolsDemo.Choice) {
        guard !isSyncingSelector else { return }
        tour?.interact()
        returningFromDock = false
        guard cancelOpening != nil || choice != demo.choice || demo.isMinimized else { return }
        demo.choose(choice)
        open()
    }

    private func handle(_ action: ToolsStage.Action) {
        if case .dockedFromEdge = action { return scratchLanded() }
        tour?.interact()
        returningFromDock = false
        apply(action)
    }

    private func apply(_ action: ToolsStage.Action) {
        var ended: ToolsDemo.Tool?
        switch action {
        case .toggle(let tool): cancelOpening == nil ? demo.toggle(tool) : demo.choose(tool.choice)
        case .minimize: demo.minimize()
        case .dock: demo.choose(.dock)
        case .dockedFromEdge: return scratchLanded()
        case .end(let tool):
            demo.end(tool)
            ended = tool
        case .selectFile(let index):
            demo.selectFile(index)
            stage?.render(demo)
            return
        }
        cancelOpening?()
        cancelOpening = nil
        show(ending: ended)
    }

    private func show(ending ended: ToolsDemo.Tool? = nil) {
        heading?.show(demo.choice)
        stage?.show(demo.place, ending: ended)
        if !demo.showsScratch {
            scratchPlayer?.stop()
            scratch = nil
        }
        stage?.render(demo)
        syncSelector()
        syncKeyboard()
    }

    private func playScratch() -> NSView {
        guard let scratchPlayer else { return NSView() }
        let transcript = scratchPlayer.play(demo.scratch) { [weak self] in
            self?.demo.scratch = $0
            self?.played()
            if $0.nextDelay == nil, self?.nextChoice == .dock {
                self?.tour?.restart(after: Motion.Sample.readingBeat + Motion.Sample.cue)
            }
        }[0]
        scratch = transcript
        return transcript
    }

    // It slid in from out of sight at one size, so only a new layout tells it that it shows.
    private func scratchLanded() {
        scratch?.needsLayout = true
        restartBlinks()
    }

    private func played() {
        stage?.render(demo)
        restartBlinks()
    }

    // One terminal has the keyboard: the one in the float, else the docked one, else the conversation.
    private func syncKeyboard() {
        conversation?.isFocused = demo.place == ToolsDemo.Place()
        scratch?.isFocused = demo.place.float != .lazygit
        restartBlinks()
    }

    // The two play on their own, so either one's step starts both blinks over, which opposes a focused and an unfocused one.
    private func restartBlinks() {
        for transcript in [conversation, scratch] { transcript?.refreshBlink() }
    }

    private func syncSelector() {
        guard let selector, let index = ToolsDemo.Choice.allCases.firstIndex(of: demo.choice),
            selector.selectedIndex != index
        else { return }
        isSyncingSelector = true
        selector.select(index)
        isSyncingSelector = false
    }
}
