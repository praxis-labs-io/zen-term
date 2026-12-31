final class PickersScreen: OnboardingStep {
    let idea = StepIdea(
        icon: "search", title: "Open anything by name",
        text: "Workspaces, commands and agents each have a picker. Type a few letters, then press Return.",
        shortcut: .findCommand)
    private let open: () -> OpenWorkspaces
    private(set) var selected = PickerExample.workspaces

    init(open: @escaping () -> OpenWorkspaces) {
        self.open = open
    }

    func mount(_ context: OnboardingStepContext) -> OnboardingStepPiece {
        let view = PickersView(selected: selected, open: open()) { [weak self] in self?.selected = $0 }
        return OnboardingStepPiece(
            view: view, focusStops: { [weak view] in view?.focusStops ?? [] },
            initialFocus: context.direction == .forward ? view.picker.queryField : nil)
    }
}
