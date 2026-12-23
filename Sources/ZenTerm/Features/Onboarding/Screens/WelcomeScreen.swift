import AppKit

final class WelcomeScreen: OnboardingScreen {
    func mount(_ context: OnboardingScreenContext) -> ShowcaseWindow.Composition {
        context.placeholder(
            "Welcome to ZenTerm", subtitle: "One workspace for you and your agents.",
            action: ShowcaseAction("Get Started", onTap: context.advance))
    }
}
