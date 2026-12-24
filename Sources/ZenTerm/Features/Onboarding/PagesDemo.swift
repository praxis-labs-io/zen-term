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
                    .init(delay: 0.65, action: .type(request)),
                    .init(delay: 0.2, action: .submit),
                    .init(delay: 0.2, action: .add(.working("Reading \(source)…"))),
                    .init(
                        delay: 0.5,
                        action: .write([
                            [.init(text: "● Read(\(source))", tone: .strong)]
                        ])),
                    .init(delay: 0.3, action: .add(.working("Building \(file)…"))),
                    .init(
                        delay: 0.55,
                        action: .write([
                            [.init(text: "● Write(\(file))", tone: .strong)],
                            [.init(text: "  + \(change)", tone: .success)],
                        ])),
                    .init(
                        delay: 0.35, action: .write([SampleTerminal.command("zen pane open \(file) --drawer right")])),
                    .init(delay: 0.08, action: .openDrawer),
                    .init(delay: 0.35, action: .add(.reply(response))),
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
                    .init(delay: 0.5, action: .type(request)),
                    .init(delay: 0.2, action: .submit),
                    .init(delay: 0.25, action: .add(.working("Reading \(source)…"))),
                    .init(
                        delay: 0.45,
                        action: .write([
                            [.init(text: "● Update(\(source))", tone: .strong)],
                            [.init(text: "  + \(change)", tone: .success)],
                            [.init(text: "  + <RecurringPayment frequency={repeat} />", tone: .success)],
                        ])),
                    .init(delay: 0.45, action: .write([SampleTerminal.command("pnpm build")])),
                    .init(
                        delay: 0.55,
                        action: .write([
                            [.init(text: "✓ 68 modules · dist/folio.html", tone: .success)]
                        ])),
                    .init(
                        delay: 0.35,
                        action: .write([SampleTerminal.command("zen pane open dist/folio.html --drawer right")])),
                    .init(delay: 0.08, action: .openDrawer),
                    .init(delay: 0.4, action: .add(.reply(response))),
                ])
        }
    }

    static let examples = [
        Example(
            title: "Markdown", file: "payments.md", project: "folio",
            request: "Diagram recurring payments in Markdown.", source: "src/schedule.ts",
            change: "Mermaid flow, repeat rules and examples",
            response: "The guide covers the first transfer, repeat dates and what happens in short months."),
        Example(
            title: "Dev App", file: "folio.html", project: "folio",
            request: "Add recurring payments and open Folio.", source: "src/Payments.tsx",
            change: "<ScheduleTab payments={upcoming} />",
            response: "Open Schedule to set the repeat interval. Confirm to see the next payment on the calendar."),
        Example(
            title: "Tracker", file: "tracker.html", project: "folio",
            request: "Track the recurring payments rollout.", source: "tracker/data.json",
            change: "Waves, filters and dependencies",
            response: "Open Needs You for the decisions that need review. Expand a task to see what it unblocks."),
        Example(
            title: "Design", file: "artboards.html", project: "folio",
            request: "Design the Folio payment flow. Show the Studio card in three palettes.",
            source: "src/StudioCard.tsx", change: "Four artboards and three color palettes",
            response: "Pan between screens or use the grid. Pick a swatch to compare the palettes across Folio."),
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
