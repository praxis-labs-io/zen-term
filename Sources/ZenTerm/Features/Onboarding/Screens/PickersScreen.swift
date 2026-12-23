final class PickersScreen: OnboardingScreen {
    private(set) var selected = PickerExample.workspaces

    func mount(_ context: OnboardingScreenContext) -> ShowcaseWindow.Composition {
        let view = PickersView(selected: selected) { [weak self] in self?.selected = $0 }
        context.lifetime.onCancel { [weak view] in view?.stopMotion() }
        return ShowcaseWindow.Composition(
            content: view, scrolls: true, focusStops: view.focusStops,
            initialFocus: context.direction == .forward ? view.picker.queryField : nil)
    }
}
