import AgentSetup
import AppKit

final class ConnectScreen: OnboardingScreen {
    private typealias Space = ChromeMetrics.Spacing
    let optIn: AgentOptIn
    var onFinalAction: ((AgentOptIn.FinalAction) -> Void)?

    init(setup: AgentOptIn.Setup) {
        optIn = AgentOptIn(setup: setup)
    }

    func mount(_ context: OnboardingScreenContext) -> ShowcaseWindow.Composition {
        let heading = ShowcaseHeading(
            "Connect your agents",
            subtitle: "With the zen CLI, agents can run commands, start helpers and message each other.")
        let rows = ManagedAgent.allCases.enumerated().map { index, agent in
            AgentOptInRow(agent: agent, optIn: optIn, separated: index > 0)
        }
        let note = EmptyStateLabel(
            "ZenTerm adds instructions to the agents you select.\n"
                + "You can remove them in Settings. This doesn't install an agent.")
        note.alignment = .center
        let commands = CommandExample(context.lifetime)
        let content = AgentOptInColumn(heading: heading, commands: commands, rows: rows, note: note)
        optIn.begin { [weak self, optIn] in
            for row in rows { row.update() }
            self?.onFinalAction?(optIn.finalAction)
        }
        context.lifetime.onCancel { [optIn] in optIn.end() }
        heading.wantsLayer = true
        Motion.Showcase.assemble(heading, from: context.direction == .forward ? -Space.s16 : Space.s16)
        Motion.Showcase.cascade([commands] + rows + [note], from: -Space.s20)
        return ShowcaseWindow.Composition(
            content: content, scrolls: true, focusStops: rows.map(\.toggle))
    }
}
