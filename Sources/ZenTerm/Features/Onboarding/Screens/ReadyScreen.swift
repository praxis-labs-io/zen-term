import AppKit

final class ReadyScreen: OnboardingStep {
    let idea = StepIdea(
        icon: "circle-check", title: "You're ready", text: "Go straight to your own projects.")

    func mount(_ context: OnboardingStepContext) -> OnboardingStepPiece {
        let rows = StepShortcut.allCases.map { StepShortcutRow($0) }
        let caption = SectionCaption("Shortcuts to know")
        let list = NSStackView(views: rows)
        list.orientation = .vertical
        list.spacing = 0
        for row in rows { row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true }
        return OnboardingStepPiece(view: StepPieceView(rows.allSatisfy(\.isHidden) ? [] : [caption, list]))
    }
}
