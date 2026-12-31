// A step after the welcome keeps its choices across visits. The view it makes belongs to one visit.
protocol OnboardingStep: AnyObject {
    var idea: StepIdea { get }
    func mount(_ context: OnboardingStepContext) -> OnboardingStepPiece
}
