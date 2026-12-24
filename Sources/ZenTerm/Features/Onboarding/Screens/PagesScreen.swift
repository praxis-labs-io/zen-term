import AppKit

final class PagesScreen: OnboardingScreen {
    private var demo = PagesDemo()
    private weak var tour: PagesTour?

    func mount(_ context: OnboardingScreenContext) -> ShowcaseWindow.Composition {
        let results = PagesDemo.examples.map { SamplePageResult(file: $0.file) }
        let player = SampleSessionPlayer(clock: context.lifetime.clock)
        let stage = PagesStage()
        let choose = { [weak self, weak stage] (index: Int) in
            guard let self, let stage, let edge = demo.select(index) else { return }
            render(stage, player: player, results: results, edge: edge)
        }
        let selector = SegmentedControl(
            options: PagesDemo.examples.map(\.title), selectedIndex: demo.selection, notifiesOnReselect: true
        ) { [weak self] index in
            self?.tour?.moves.cancel()
            choose(index)
        }
        selector.setAccessibilityLabel("Page example")
        let visit = PagesTour(clock: context.lifetime.clock) { [weak selector] index in
            selector?.setSelection(index, animated: true)
            choose(index)
        }
        tour = visit
        visit.moves.target = { [weak visit, weak selector] in
            guard let visit else { return nil }
            return selector?.optionView(at: visit.next)
        }
        let content = SamplePage(
            "Ask your agent for a page",
            subtitle: "Your agent can build a page or open a file beside your conversation.",
            example: stage, selector: selector)
        content.pause(visit.moves)
        stage.prepare(results)
        stage.onMotionChange = { [weak visit] in visit?.moves.refreshMotion() }
        for result in results {
            result.onInteraction = { [weak visit] in visit?.moves.cancel() }
        }
        visit.moves.hold(.voiceOver, NSWorkspace.shared.isVoiceOverEnabled)
        let voiceOver = NSWorkspace.shared.observe(\.isVoiceOverEnabled) { [weak visit] _, _ in
            Task { @MainActor [weak visit] in
                visit?.moves.hold(.voiceOver, NSWorkspace.shared.isVoiceOverEnabled)
            }
        }
        render(stage, player: player, results: results, edge: nil)
        context.lifetime.onCancel {
            voiceOver.invalidate()
            visit.moves.cancel()
            player.stop()
            stage.settle()
            for result in results { result.end() }
        }
        return ShowcaseWindow.Composition(
            content: content, scrolls: true, focusStops: [selector] + results)
    }

    private func render(
        _ stage: PagesStage, player: SampleSessionPlayer, results: [SamplePageResult],
        edge: WindowController.SlideEdge?
    ) {
        stage.settle()
        let result = results[demo.selection]
        tour?.showing(demo.selection, session: demo.session)
        let transcript = player.play(demo.session) { [weak self, weak result, weak player] session in
            self?.demo.session = session
            guard let result else { return }
            player?.waitForPage(session.isExpanded && !result.revealed)
            result.progress(session)
            self?.tour?.progress(session, revealed: result.revealed)
        }[0]
        let example = PagesDemo.examples[demo.selection]
        let agent = PaneHeader.Content(
            process: .forAgent("Claude Code"), name: "claude", path: example.path)
        let file = URL(filePath: "/\(example.file)", directoryHint: .notDirectory)
        let header = PaneHeader.Content(
            process: .forPage(file: file, contentType: nil), name: example.isApp ? "Folio" : example.file,
            path: example.isApp ? "dist/folio.html" : nil)
        for (index, result) in results.enumerated() {
            result.selected = index == demo.selection
            result.onReveal = nil
        }
        result.removeFromSuperview()
        result.reapplyTheme()
        let conversation = SamplePane.make(agent, content: transcript, isFocused: true)
        let page = PanelHostView(
            content: result, header: PaneHeader(content: header, controls: [], onControl: { _ in }),
            fillsContent: true, edgeToEdge: example.isApp || example.file == "artboards.html", onFocusRequest: {})
        result.onFocusChange = { [weak conversation, weak page, weak transcript] focused in
            conversation?.isFocused = !focused
            transcript?.isFocused = !focused
            page?.isFocused = focused
        }
        let pair = PagePair(conversation, page)
        pair.onLand = { [weak result] in result?.endTransition() }
        result.onReveal = { [weak self, weak pair, weak player] in
            pair?.open(animated: true)
            player?.waitForPage(false)
            if let self { tour?.progress(demo.session, revealed: true) }
        }
        player.waitForPage(demo.session.isExpanded && !result.revealed)
        result.progress(demo.session)
        if result.revealed { pair.open(animated: false) }
        stage.show(pair, from: edge)
        tour?.progress(demo.session, revealed: result.revealed)
    }
}
