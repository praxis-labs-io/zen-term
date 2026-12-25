struct PagesDemo {
    struct Example {
        let title: String
        let file: String
        let project: String
        let request: String
        let source: String
        let change: String
        let response: String

        var path: String { "~/Dev/\(project)" }

        var isApp: Bool { file == "folio.html" }

        var session: SampleSession {
            if isApp { return appSession }
            return SampleSession(
                [.claude(in: project, at: path)],
                steps: [
                    .init(delay: 0.4, action: .type(request)),
                    .init(delay: 0.16, action: .submit),
                    .init(delay: 0.1, action: .add(.working("Reading \(source)…"))),
                    .init(
                        delay: 0.24,
                        action: .write([
                            [.init(text: "● Read(\(source))", tone: .strong)]
                        ])),
                    .init(delay: 0.16, action: .add(.working("Building \(file)…"))),
                    .init(
                        delay: 0.3,
                        action: .write([
                            [.init(text: "● Write(\(file))", tone: .strong)],
                            [.init(text: "  + \(change)", tone: .success)],
                        ])),
                    .init(
                        delay: 0.23, action: .write([SampleTerminal.command("zen pane open \(file) --drawer right")])),
                    .init(delay: 0.08, action: .openDrawer),
                    .init(delay: 0.39, action: .add(.reply(response))),
                ])
        }
        private var appSession: SampleSession {
            SampleSession(
                [
                    .claude(
                        in: project, at: path,
                        after: [
                            .request("Use Juniper for our Studio card."),
                            .reply("The card now uses the Juniper palette."),
                        ])
                ],
                steps: [
                    .init(delay: 0.4, action: .type(request)),
                    .init(delay: 0.16, action: .submit),
                    .init(delay: 0.12, action: .add(.working("Reading \(source)…"))),
                    .init(
                        delay: 0.3,
                        action: .write([
                            [.init(text: "● Update(\(source))", tone: .strong)],
                            [.init(text: "  + \(change)", tone: .success)],
                            [.init(text: "  + <RecurringPayment frequency={repeat} />", tone: .success)],
                        ])),
                    .init(delay: 0.2, action: .write([SampleTerminal.command("pnpm build")])),
                    .init(
                        delay: 0.33,
                        action: .write([
                            [.init(text: "✓ 68 modules · dist/folio.html", tone: .success)]
                        ])),
                    .init(
                        delay: 0.18,
                        action: .write([SampleTerminal.command("zen pane open dist/folio.html --drawer right")])),
                    .init(delay: 0.08, action: .openDrawer),
                    .init(delay: 0.39, action: .add(.reply(response))),
                ])
        }
    }

    static let examples = [
        Example(
            title: "Markdown", file: "payments.md", project: "folio",
            request: "Diagram recurring payments in Markdown.", source: "src/schedule.ts",
            change: "Mermaid flow, repeat rules and examples",
            response: "The guide shows how repeat dates work in short months."),
        Example(
            title: "Dev App", file: "folio.html", project: "folio",
            request: "Add recurring payments and open Folio.", source: "src/Payments.tsx",
            change: "<ScheduleTab payments={upcoming} />",
            response: "Set a repeat interval in Schedule to update the calendar."),
        Example(
            title: "Tracker", file: "tracker.html", project: "folio",
            request: "Track the recurring payments rollout.", source: "tracker/data.json",
            change: "Waves, filters and dependencies",
            response: "Open Needs You to review the rollout decisions."),
        Example(
            title: "Design", file: "artboards.html", project: "folio",
            request: "Show Folio in three palettes.",
            source: "src/StudioCard.tsx", change: "Four artboards and three color palettes",
            response: "Pick a swatch to compare all four screens."),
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
