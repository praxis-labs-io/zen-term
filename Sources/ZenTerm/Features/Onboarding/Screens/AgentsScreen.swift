import AgentSetup
import AppKit

final class AgentsScreen: OnboardingStep {
    let idea = StepIdea(
        icon: "bot", title: "Connect your agents",
        text: "Connected agents can run commands, open pages and start helpers.", shortcut: .nextAgent)
    let optIn: AgentOptIn
    var onChange: () -> Void = {}

    init(setup: AgentOptIn.Setup) {
        optIn = AgentOptIn(setup: setup)
    }

    func mount(_ context: OnboardingStepContext) -> OnboardingStepPiece {
        let rows = ManagedAgent.allCases.map { AgentOptInRow(agent: $0, optIn: optIn) }
        let caption = SectionCaption("Your agents")
        let view = StepPieceView(
            [caption] + rows, legend: AgentStateKey(),
            note: "This doesn't install an agent. You can remove these in Settings → Agents.")
        optIn.begin { [weak self] in
            for row in rows { row.update() }
            self?.onChange()
        }
        context.lifetime.onCancel { [optIn] in optIn.end() }
        for (above, below) in zip(rows, rows.dropFirst()) {
            above.onArrowDown = { [weak below] in below?.takeFocus(orPassTo: \.onArrowDown) }
            below.onArrowUp = { [weak above] in above?.takeFocus(orPassTo: \.onArrowUp) }
        }
        return OnboardingStepPiece(view: view, focusStops: { rows })
    }
}

extension AgentOptInRow {
    // An agent already set up takes no focus, so the keyboard passes over it.
    fileprivate func takeFocus(orPassTo next: KeyPath<AgentOptInRow, (() -> Void)?>) {
        if acceptsFirstResponder { window?.makeFirstResponder(self) } else { self[keyPath: next]?() }
    }
}
