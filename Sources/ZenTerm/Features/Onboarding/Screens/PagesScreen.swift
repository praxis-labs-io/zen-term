import AppKit

final class PagesScreen: OnboardingScreen {
    private var demo = PagesDemo()

    func mount(_ context: OnboardingScreenContext) -> ShowcaseWindow.Composition {
        let results = PagesDemo.examples.map { SamplePageResult(file: $0.file) }
        let player = SampleSessionPlayer(clock: context.lifetime.clock)
        let stage = PagesStage()
        let selector = SegmentedControl(
            options: PagesDemo.examples.map(\.title), selectedIndex: demo.selection
        ) { [weak self, weak stage] index in
            guard let self, let stage, let edge = demo.select(index) else { return }
            render(stage, player: player, results: results, edge: edge)
        }
        selector.setAccessibilityLabel("Page example")
        stage.prepare(results)
        render(stage, player: player, results: results, edge: nil)
        context.lifetime.onCancel {
            player.stop()
            stage.settle()
            for result in results { result.end() }
        }
        return ShowcaseWindow.Composition(
            content: SamplePage(
                "Ask your agent for a page",
                subtitle: "Your agent can build a page or open a file beside your conversation.",
                example: stage, selector: selector),
            scrolls: true, focusStops: [selector] + results)
    }

    private func render(
        _ stage: PagesStage, player: SampleSessionPlayer, results: [SamplePageResult],
        edge: WindowController.SlideEdge?
    ) {
        stage.settle()
        let result = results[demo.selection]
        let transcript = player.play(demo.session) { [weak self, weak result, weak player] session in
            self?.demo.session = session
            guard let result else { return }
            player?.waitForPage(session.isExpanded && !result.revealed)
            result.progress(session)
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
        result.onReveal = { [weak pair, weak player] in
            pair?.open(animated: true)
            player?.waitForPage(false)
        }
        player.waitForPage(demo.session.isExpanded && !result.revealed)
        result.progress(demo.session)
        if result.revealed { pair.open(animated: false) }
        stage.show(pair, from: edge)
    }
}
