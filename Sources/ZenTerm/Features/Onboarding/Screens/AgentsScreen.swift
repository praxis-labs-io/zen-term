final class AgentsScreen: OnboardingScreen {
    private(set) var demo = AgentsDemo()

    func mount(_ context: OnboardingScreenContext) -> ShowcaseWindow.Composition {
        let example = AgentsExample(
            clock: context.lifetime.clock, read: { [self] in demo }, write: { [self] change in change(&demo) })
        example.start()
        _ = SampleInput(example.tour, in: [example.stage], lifetime: context.lifetime)
        context.lifetime.onCancel { example.stop() }
        return ShowcaseWindow.Composition(
            content: SamplePage(
                "Follow your agents",
                subtitle: "Switch between agents in tabs. Select a helper to see its work in a float.",
                example: example.stage),
            scrolls: true, focusStops: example.focusStops)
    }
}
