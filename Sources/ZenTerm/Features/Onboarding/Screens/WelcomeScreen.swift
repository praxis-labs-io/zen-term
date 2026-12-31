import AppKit

final class WelcomeScreen: OnboardingScreen {
    private weak var stage: ShowcaseBrandStage?

    func mount(_ context: OnboardingScreenContext) -> ShowcaseWindow.Composition {
        let start = ShowcaseAction("Get Started", size: .welcome, softensLightGradient: true, onTap: context.advance)
        let stage = ShowcaseBrandStage(
            title: "Welcome to ZenTerm", subtitle: "One workspace for you and your agents.", actions: start,
            lifetime: context.lifetime)
        self.stage = stage
        return ShowcaseWindow.Composition(content: stage, focusStops: [start])
    }

    // The stage to land on the next screen, or nil when it only changes screens.
    func leave() -> ShowcaseBrandStage? {
        guard !Motion.isReduceMotionEnabled() else { return nil }
        stage?.leave()
        return stage
    }
}
