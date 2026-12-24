import AppKit

// The agents step's fixture: four example conversations, the one selected, and what its notice has been told.
struct AgentsDemo {
    struct Conversation {
        let title: String
        let tabTitle: String
        let project: String
        let header: PaneHeader.Content
        var state: AttentionTone
        // Nil for a conversation with a tab of its own.
        var parent: Int?
        var session: SampleSession
    }

    var conversations = Self.examples
    private(set) var selection = 0
    private(set) var isNoticeDismissed = false
    enum Beat {
        case delegate, inspect, report, finishSpec, block, visit

        var delay: TimeInterval {
            switch self {
            case .delegate: Motion.AgentSample.delegate
            case .inspect: Motion.AgentSample.inspect
            case .report: Motion.AgentSample.report
            case .finishSpec: Motion.AgentSample.finishSpec
            case .block: Motion.AgentSample.block
            case .visit: Motion.AgentSample.attentionMove
            }
        }
    }

    private(set) var beat: Beat? = .delegate
    let waiting = 3
    var showsNotice: Bool { conversations[waiting].state == .blocked && selection != waiting && !isNoticeDismissed }
    var tabs: [Int] { conversations.indices.filter { conversations[$0].parent == nil } }
    var parent: Int { parent(of: selection) }
    var tab: Int { tabs.firstIndex(of: parent) ?? 0 }
    var helper: Int? { selection == parent ? nil : selection }

    func parent(of index: Int) -> Int { conversations[index].parent ?? index }

    // What a parent's tab says for it and its helpers.
    func tones(of parent: Int) -> Set<AttentionTone> {
        Set(conversations.indices.filter { self.parent(of: $0) == parent }.map { conversations[$0].state })
    }

    // Seeing the waiting agent forgets a dismissal, so the notice is back on leaving it.
    mutating func select(_ index: Int) {
        settle()
        show(index)
    }

    mutating func advance() {
        switch beat {
        case .delegate:
            conversations[1].state = .working
            beat = .inspect
        case .inspect:
            show(1)
            beat = .report
        case .report:
            conversations[1].state = .done
            show(0)
            beat = .finishSpec
        case .finishSpec:
            conversations[2].state = .done
            beat = .block
        case .block:
            conversations[waiting].state = .blocked
            beat = .visit
        case .visit:
            beat = nil
            show(waiting)
        case nil: break
        }
    }

    mutating func settle() {
        beat = nil
        conversations[1].state = conversations[1].session.remaining > 0 ? .working : .done
        conversations[2].state = .done
        conversations[waiting].state = .blocked
    }

    mutating func dismissNotice() {
        beat = nil
        isNoticeDismissed = true
    }

    mutating func replayNotice() { isNoticeDismissed = false }

    private mutating func show(_ index: Int) {
        selection = index
        if index == waiting { isNoticeDismissed = false }
    }
}

extension AgentsDemo {
    static let examples = [
        Conversation(
            title: "Build the status page", tabTitle: "Status page", project: "Pulse",
            header: claudeHeader(at: "~/Dev/pulse"), state: .working,
            session: SampleSession(
                [SampleTerminal.claude(in: "pulse", at: "~/Dev/pulse")],
                steps: [
                    .init(delay: 0.5, action: .type("Build the API status page. Have Pi test alerts.")),
                    .init(delay: 0.25, action: .submit),
                    .init(delay: 0.2, action: .add(.working("Reading src/api/status.ts…"))),
                    .init(delay: 1.1, action: .add(.reply("I'm connecting the uptime chart to the API."))),
                    .init(delay: 0.5, action: .add(.reply("Pi is testing what happens when a service goes down."))),
                    .init(
                        delay: 0.4,
                        action: .write([
                            [.init(text: "● Update(src/StatusPage.tsx)", tone: .strong)],
                            [.init(text: "  + <UptimeChart checks={checks} />", tone: .success)],
                            [.init(text: "  + <IncidentList items={incidents} />", tone: .success)],
                        ])),
                    .init(delay: 0.75, action: .add(.working("Checking the incident feed…"))),
                ])),
        Conversation(
            title: "Test outage alerts", tabTitle: "Test outage alerts", project: "Pulse",
            header: piHeader(at: "~/Dev/pulse"), state: .idle, parent: 0,
            session: SampleSession(
                [pi("Check that a brief outage doesn't wake the on-call team.", at: "~/Dev/pulse")],
                steps: [
                    .init(delay: 0.4, action: .write([SampleTerminal.command("pnpm test alerts.test.ts")])),
                    .init(delay: 1, action: .add(.reply("The first two missed checks stayed quiet."))),
                    .init(delay: 0.7, action: .add(.reply("I'm testing whether the third sends a single alert."))),
                    .init(
                        delay: 0.5,
                        action: .write([
                            [.init(text: "✓ single alert on miss #3", tone: .success)],
                            [.init(text: "✓ recovery resets the counter", tone: .success)],
                        ])),
                    .init(delay: 0.4, action: .add(.reply("Both checks pass. I sent Claude the results."))),
                ])),
        Conversation(
            title: "Write the API spec", tabTitle: "API spec", project: "Pulse API",
            header: piHeader(at: "~/src/pulse-api"), state: .working,
            session: SampleSession(
                [pi("Document how the status page should fetch incidents.", at: "~/src/pulse-api")],
                steps: [
                    .init(
                        delay: 0.4,
                        action: .write([
                            [.init(text: "GET /v1/incidents?limit=20", tone: .place)],
                            [.init(text: "200  { items: Incident[], next: string | null }")],
                        ])),
                    .init(delay: 0.9, action: .add(.reply("The spec is ready."))),
                    .init(delay: 0.6, action: .add(.reply("It has the response format and the retry rules."))),
                    .init(
                        delay: 0.5,
                        action: .write([[.init(text: "✓ ", tone: .success), .init(text: "Saved docs/incidents.md")]])),
                ])),
        Conversation(
            title: "Deploy to staging", tabTitle: "Deploy", project: "Infrastructure",
            header: claudeHeader(at: "~/src/infrastructure"), state: .working,
            session: SampleSession(
                [
                    SampleTerminal.claude(
                        in: "infrastructure", at: "~/src/infrastructure",
                        after: [.request("Deploy the new status page to staging.")])
                ],
                steps: [
                    .init(delay: 0.3, action: .write([SampleTerminal.command("pnpm deploy --dry-run")])),
                    .init(
                        delay: 0.35,
                        action: .write([
                            [.init(text: "✓ checks passed", tone: .success)],
                            [.init(text: "  staging   9ef601a → b7e42f9", tone: .pending)],
                        ])),
                    .init(delay: 0.5, action: .add(.reply("Deploying replaces the build the team is testing."))),
                    .init(delay: 0.6, action: .add(.reply("Should I go ahead?"))),
                    .init(delay: 0.3, action: .add(.working("Waiting for your approval"))),
                ])),
    ]

    private static func claudeHeader(at path: String) -> PaneHeader.Content {
        PaneHeader.Content(process: ProcessIcon.forAgent("claude"), name: "Claude Code", path: path)
    }

    private static func piHeader(at path: String) -> PaneHeader.Content {
        PaneHeader.Content(process: ProcessIcon.forAgent("pi"), name: "Pi", path: path)
    }

    private static func pi(_ request: String, at path: String) -> SampleTerminal {
        SampleTerminal(
            blocks: [.request(request)],
            composer: SampleTerminal.Composer(status: [.init(text: path, tone: .subtle)]))
    }
}
