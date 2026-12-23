final class PagesScreen: OnboardingScreen {
    func mount(_ context: OnboardingScreenContext) -> ShowcaseWindow.Composition {
        context.placeholder("Ask your agent for a page")
    }
}
