import AppKit

// The agents step's fixture: four example conversations, the one selected, and what its notice has been told.
struct AgentsDemo {
    struct Conversation {
        let title: String
        let tabTitle: String
        let project: String
        let header: PaneHeader.Content
        let state: AttentionTone
        // Nil for a conversation with a tab of its own.
        var parent: Int?
        var session: SampleSession
    }

    var conversations = Self.examples
    private(set) var selection = 0
    private(set) var isNoticeDismissed = false
    // Until the person does something, the example visits the waiting agent once.
    private(set) var isMovePending = true

    var waiting: Int { conversations.firstIndex { $0.state == .blocked } ?? 0 }
    var showsNotice: Bool { selection != waiting && !isNoticeDismissed }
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
        isMovePending = false
        show(index)
    }

    mutating func visitWaiting() {
        guard isMovePending else { return }
        isMovePending = false
        show(waiting)
    }

    mutating func dismissNotice() {
        isMovePending = false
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
                    .init(delay: 0.5, action: .type("Build a status page for our API. Ask Pi to check the alerts.")),
                    .init(delay: 0.25, action: .submit),
                    .init(delay: 0.2, action: .add(.working("Working…"))),
                    .init(delay: 1.1, action: .add(.reply("I'm connecting the uptime chart to the API."))),
                    .init(delay: 0.5, action: .add(.reply("Pi is testing what happens when a service goes down."))),
                    .init(delay: 0.4, action: .add(.working("Editing StatusPage.tsx"))),
                ])),
        Conversation(
            title: "Test outage alerts", tabTitle: "Test outage alerts", project: "Pulse",
            header: piHeader(at: "~/Dev/pulse"), state: .working, parent: 0,
            session: SampleSession(
                [pi("Check that a brief outage doesn't wake the on-call team.", at: "~/Dev/pulse")],
                steps: [
                    .init(delay: 0.4, action: .add(.working("Working…"))),
                    .init(delay: 1, action: .add(.reply("The first two missed checks stayed quiet."))),
                    .init(delay: 0.7, action: .add(.reply("I'm testing whether the third sends a single alert."))),
                    .init(delay: 0.5, action: .add(.working("Running alerts.test.ts"))),
                ])),
        Conversation(
            title: "Write the API spec", tabTitle: "API spec", project: "Pulse API",
            header: piHeader(at: "~/src/pulse-api"), state: .done,
            session: SampleSession(
                [pi("Document how the status page should fetch incidents.", at: "~/src/pulse-api")],
                steps: [
                    .init(delay: 0.4, action: .add(.working("Working…"))),
                    .init(delay: 0.9, action: .add(.reply("The spec is ready."))),
                    .init(delay: 0.6, action: .add(.reply("It has the response format and the retry rules."))),
                    .init(
                        delay: 0.5,
                        action: .write([[.init(text: "✓ ", tone: .success), .init(text: "Saved docs/incidents.md")]])),
                ])),
        Conversation(
            title: "Deploy to staging", tabTitle: "Deploy", project: "Infrastructure",
            header: claudeHeader(at: "~/src/infrastructure"), state: .blocked,
            session: SampleSession(
                [
                    SampleTerminal.claude(
                        in: "infrastructure", at: "~/src/infrastructure",
                        after: [.request("Deploy the new status page to staging.")])
                ],
                steps: [
                    .init(delay: 0.3, action: .add(.reply("The checks passed."))),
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
