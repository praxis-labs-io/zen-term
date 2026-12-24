import AppKit

final class PagesScreen: OnboardingScreen {
    #if DEBUG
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
            let transcript = player.play(demo.session) { [weak self] in self?.demo.session = $0 }[0]
            let example = PagesDemo.examples[demo.selection]
            let agent = PaneHeader.Content(
                process: .forAgent("Claude Code"), name: "claude", path: example.path)
            let file = URL(filePath: "/\(example.file)", directoryHint: .notDirectory)
            let header = PaneHeader.Content(
                process: .forPage(file: file, contentType: nil), name: example.file, path: nil)
            for (index, result) in results.enumerated() { result.selected = index == demo.selection }
            let result = results[demo.selection]
            result.removeFromSuperview()
            result.reapplyTheme()
            stage.show(
                conversation: SamplePane.make(agent, content: transcript, isFocused: true),
                result: SamplePane.make(header, content: result), from: edge)
        }
    #else
        func mount(_ context: OnboardingScreenContext) -> ShowcaseWindow.Composition {
            context.placeholder("Ask your agent for a page")
        }
    #endif
}
