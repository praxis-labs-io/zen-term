import AppKit

final class WelcomeScreen: OnboardingScreen {
    func mount(_ context: OnboardingScreenContext) -> ShowcaseWindow.Composition {
        let start = ShowcaseAction("Get Started", size: .welcome, softensLightGradient: true, onTap: context.advance)
        let stage = ShowcaseBrandStage(
            title: "Welcome to ZenTerm", subtitle: "One workspace for you and your agents.", actions: start,
            lifetime: context.lifetime)
        return ShowcaseWindow.Composition(content: stage, focusStops: [start])
    }
}
