#if DEBUG
    struct PagesDemo {
        struct Example {
            let title: String
            let file: String
            let project: String
            let request: String
            let response: String

            var path: String { "~/Dev/\(project)" }

            var session: SampleSession {
                SampleSession(
                    [.claude(in: project, at: path)],
                    steps: [
                        .init(delay: 0.65, action: .type(request)),
                        .init(delay: 0.2, action: .submit),
                        .init(delay: 0.14, action: .add(.working("Working…"))),
                        .init(delay: 0.6, action: .add(.reply(response))),
                    ])
            }
        }

        static let examples = [
            Example(
                title: "Spec", file: "alert-spec.html", project: "pulse",
                request: "Diagram when to send an uptime alert.",
                response: "I wrote a spec with three failure scenarios. Open one to see when the team gets a page."),
            Example(
                title: "Tracker", file: "tracker.html", project: "zen-term",
                request: "Which rollout tasks need my input?",
                response: "I mapped the rollout by wave. Choose Needs You to see what’s waiting for your input."),
            Example(
                title: "Design", file: "status-designs.html", project: "pulse",
                request: "Show two designs for our status page.",
                response: "One leads with response time, the other with uptime. Pick one to preview a reply."),
            Example(
                title: "Markdown", file: "v2.1.0.md", project: "zen-term",
                request: "Open the ZenTerm 2.1 release notes.",
                response:
                    "I opened docs/release-notes/v2.1.0.md. See Pages for how to open sites and files beside your terminal."
            ),
        ]

        private(set) var selection = 0
        private var sessions = examples.map(\.session)

        var session: SampleSession {
            get { sessions[selection] }
            set { sessions[selection] = newValue }
        }

        mutating func select(_ index: Int) -> WindowController.SlideEdge? {
            guard index != selection else { return nil }
            defer { selection = index }
            return index > selection ? .fromRight : .fromLeft
        }
    }
#endif
