import AppKit

// A step after the welcome keeps its choices across visits. The view it makes belongs to one visit.
protocol OnboardingStep: AnyObject {
    var idea: StepIdea { get }
    func mount(_ context: OnboardingStepContext) -> OnboardingStepPiece
}

struct OnboardingStepContext {
    let lifetime: ShowcaseLifetime
    let direction: OnboardingNavigation.Direction
}

// The right card's part of a step.
struct OnboardingStepPiece {
    let view: NSView
    var focusStops: () -> [NSView] = { [] }
    // Nil leaves the keyboard on the footer.
    var initialFocus: NSView?
}
