import AppKit

final class WelcomeScreen {
    private weak var stage: ShowcaseBrandStage?

    func mount(_ lifetime: ShowcaseLifetime, advance: @escaping () -> Void) -> ShowcaseWindow.Composition {
        let start = ShowcaseAction("Get Started", size: .welcome, softensLightGradient: true, onTap: advance)
        let stage = ShowcaseBrandStage(
            title: "Welcome to ZenTerm", subtitle: "One workspace for you and your agents.", actions: start,
            lifetime: lifetime)
        self.stage = stage
        return ShowcaseWindow.Composition(content: stage, focusStops: { [start] })
    }

    func leave() -> ShowcaseBrandStage? {
        guard let stage, stage.leave() else { return nil }
        return stage
    }
}
