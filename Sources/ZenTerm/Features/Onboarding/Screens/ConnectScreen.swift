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
            subtitle: "Choose which agents can use ZenTerm to open pages, run commands and start helpers.")
        let rows = ManagedAgent.allCases.enumerated().map { index, agent in
            AgentOptInRow(agent: agent, optIn: optIn, separated: index > 0)
        }
        let note = EmptyStateLabel(
            "ZenTerm adds instructions to the agents you select.\n"
                + "You can remove them in Settings. This doesn't install an agent.")
        note.alignment = .center
        let content = NSView()
        let list = NSStackView(views: rows + [note])
        list.orientation = .vertical
        list.spacing = 0
        list.setCustomSpacing(Space.s16, after: rows[rows.count - 1])
        for view in [heading, list] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        let width = list.widthAnchor.constraint(equalToConstant: ChromeMetrics.Modal.standard)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate(
            [
                heading.topAnchor.constraint(equalTo: content.topAnchor, constant: Space.s32),
                heading.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Space.s32),
                heading.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -Space.s32),
                list.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: Space.s32),
                list.centerXAnchor.constraint(equalTo: content.centerXAnchor),
                list.leadingAnchor.constraint(greaterThanOrEqualTo: heading.leadingAnchor),
                list.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -Space.s32),
                width,
            ] + (rows + [note]).map { $0.widthAnchor.constraint(equalTo: list.widthAnchor) })
        optIn.begin { [weak self, optIn] in
            for row in rows { row.update() }
            self?.onFinalAction?(optIn.finalAction)
        }
        context.lifetime.onCancel { [optIn] in optIn.end() }
        heading.wantsLayer = true
        Motion.Showcase.assemble(heading, from: context.direction == .forward ? -Space.s16 : Space.s16)
        Motion.Showcase.cascade(rows + [note], from: -Space.s20)
        return ShowcaseWindow.Composition(content: content, scrolls: true, focusStops: rows.map(\.toggle))
    }
}
