import AppKit

// A slot owns its fixture across visits. Views and scheduled work belong to one mount.
protocol OnboardingScreen: AnyObject {
    func mount(_ context: OnboardingScreenContext) -> ShowcaseWindow.Composition
}

struct OnboardingScreenContext {
    let lifetime: ShowcaseLifetime
    let direction: OnboardingNavigation.Direction
    let advance: () -> Void

    func placeholder(_ title: String, subtitle: String = "", action: ShowcaseAction? = nil)
        -> ShowcaseWindow.Composition
    {
        let content = NSView()
        let heading = ShowcaseHeading(title, subtitle: subtitle)
        let stack = NSStackView(views: [heading] + (action.map { [$0] } ?? []))
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = ChromeMetrics.Spacing.s32
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        let inset = ChromeMetrics.Spacing.s32
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -inset),
            heading.widthAnchor.constraint(equalTo: stack.widthAnchor),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            stack.topAnchor.constraint(greaterThanOrEqualTo: content.topAnchor, constant: inset),
        ])
        stack.wantsLayer = true
        Motion.Showcase.assemble(
            stack, from: direction == .forward ? -ChromeMetrics.Spacing.s16 : ChromeMetrics.Spacing.s16)
        return ShowcaseWindow.Composition(
            content: content, scrolls: action == nil, focusStops: action.map { [$0] } ?? [])
    }
}
