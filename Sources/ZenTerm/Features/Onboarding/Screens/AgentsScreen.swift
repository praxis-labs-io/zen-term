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
        for (index, row) in rows.enumerated() {
            row.onArrowUp = { [weak view] in view?.focus(rows[..<index].reversed()) }
            row.onArrowDown = { [weak view] in view?.focus(rows[(index + 1)...]) }
        }
        return OnboardingStepPiece(view: view, focusStops: { rows })
    }
}

extension NSView {
    // An agent already connected takes no focus, so the keyboard passes over it.
    fileprivate func focus(_ rows: some Sequence<AgentOptInRow>) {
        if let row = rows.first(where: \.acceptsFirstResponder) { window?.makeFirstResponder(row) }
    }
}
