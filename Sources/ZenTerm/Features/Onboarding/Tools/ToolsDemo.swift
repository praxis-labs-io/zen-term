import AppKit
import ZenTermCore

// The tools step's fixture: which float is up, whether Scratch is docked, and how far each program has got.
struct ToolsDemo {
    enum Tool: CaseIterable {
        case lazygit, scratch

        var spec: ToolFloat { self == .lazygit ? ToolsDemo.lazygit : .scratch }

        var choice: Choice { self == .lazygit ? .lazygit : .scratch }

        init?(id: String) {
            guard let tool = Self.allCases.first(where: { $0.spec.id == id }) else { return nil }
            self = tool
        }
    }

    enum Choice: CaseIterable {
        case lazygit, scratch, dock

        var shortcut: String {
            switch self {
            case .lazygit: CommandCatalog.spec(for: .command(.openSettings)).shortcut
            case .scratch: CommandCatalog.spec(for: .toggleFloat(ToolFloat.scratch.id)).shortcut
            case .dock: ""
            }
        }

        var explanation: String {
            switch self {
            case .lazygit: "Add lazygit in Settings → Tools."
            case .scratch:
                shortcut.isEmpty
                    ? "Open Scratch, the built-in shell, from the toolbar."
                    : "Open Scratch, the built-in shell."
            case .dock: "Dock Scratch to keep a shell beside your work."
            }
        }

        var title: String {
            switch self {
            case .lazygit: ToolsDemo.lazygit.title
            case .scratch: ToolFloat.scratch.title
            case .dock: "Dock Tool"
            }
        }
    }

    struct Place: Equatable {
        var float: Tool?
        var isDocked = false
    }

    private(set) var place = Place(float: .lazygit)
    private(set) var choice = Choice.lazygit
    private(set) var running: Set<Tool> = []
    private(set) var closed: Set<Tool> = []
    private(set) var file = 0
    var conversation = Self.asked
    var scratch = Self.newShell

    var files: ArraySlice<SampleChange> { SampleChange.examples.prefix(conversation.remaining == 0 ? 3 : 2) }

    var isMinimized: Bool { place == Place() }
    var showsScratch: Bool { place.float == .scratch || place.isDocked }

    mutating func choose(_ choice: Choice) {
        switch choice {
        case .lazygit: place.float = .lazygit
        case .scratch: place = Place(float: .scratch)
        case .dock: place = Place(isDocked: true)
        }
        self.choice = choice
        markRunning()
    }

    // A toolbar button's press. Scratch comes back out of the layout, since the sample keeps one shell.
    mutating func toggle(_ tool: Tool) {
        if place.float == tool { minimize() } else { choose(tool.choice) }
    }

    mutating func minimize() {
        place.float = nil
        if place.isDocked { choice = .dock }
    }

    mutating func end(_ tool: Tool) {
        switch tool {
        case .lazygit:
            file = 0
            minimize()
        case .scratch:
            place = Place(float: place.float == .scratch ? nil : place.float)
            if choice == .dock { choice = .scratch }
            scratch = Self.newShell
        }
        running.remove(tool)
        closed.insert(tool)
    }

    mutating func selectFile(_ index: Int) {
        if files.indices.contains(index) { file = index }
    }

    mutating func markRunning() {
        if let float = place.float { running.insert(float) }
        if place.isDocked { running.insert(.scratch) }
        closed.subtract(running)
    }
}

extension ToolsDemo {
    static let project = "~/Dev/pulse"

    // An example of a tool someone adds in Settings. ZenTerm does not ship it.
    static let lazygit = ToolFloat(
        id: "lazygit", order: 1, title: "lazygit", icon: "git", command: "lazygit", dir: nil, widthFraction: 0.88,
        heightFraction: 0.82, requiresGitRepo: true, persist: .directory,
        toggle: KeyChord(command: true, shift: true, key: "l"))

    static let claude = PaneHeader.Content(
        process: ProcessIcon.forAgent("Claude Code"), name: "claude", path: project)
    static let shell = PaneHeader.Content(process: ProcessIcon.forProgram("zsh"), name: "zsh", path: project)
    static let lazygitHeader = PaneHeader.Content(
        process: ProcessIcon.forProgram(lazygit.command), name: lazygit.title)

    private static let asked = SampleSession(
        [
            .claude(
                in: "pulse", at: project,
                after: [
                    .request("Replace the latency table with uptime and recent incidents."),
                    .output([
                        [.init(text: "● Update(src/StatusPage.tsx)", tone: .strong)],
                        [.init(text: "  - <LatencyTable />", tone: .failure)],
                        [.init(text: "  + <UptimeChart />", tone: .success)],
                        [.init(text: "  + <IncidentList />", tone: .success)],
                    ]),
                    .reply("The chart uses 30 days of checks. Incidents link to their timelines."),
                    .request("Wait for three misses before paging. Cover a brief outage too."),
                    .output([
                        [.init(text: "● Update(src/alerts.ts)", tone: .strong)],
                        [.init(text: "  + if (check.misses >= 3) {", tone: .success)],
                        [.init(text: "  +   recordIncident(check)", tone: .success)],
                    ]),
                ])
        ],
        steps: [
            .init(delay: 0.55, action: .add(.working("Reading tests/checks.test.ts…"))),
            .init(delay: 0.55, action: .add(.reply("I'll simulate two misses and a recovery."))),
            .init(delay: 0.28, action: .add(.working("Writing tests/alerts.test.ts…"))),
            .init(
                delay: 0.9,
                action: .write([
                    [.init(text: "● Write(tests/alerts.test.ts)", tone: .strong)],
                    [.init(text: "  + expect(alerts).toHaveLength(0)", tone: .success)],
                ])),
            .init(
                delay: 0.48,
                action: .add(.reply("The regression test is ready. Run pnpm test to check all three suites."))),
        ])

    private static let newShell = SampleSession(
        [SampleTerminal()],
        steps: [
            .init(delay: 0.45, action: .type("git diff --stat")), .init(delay: 0.16, action: .submit),
            .init(
                delay: 0.2,
                action: .write([
                    stat("src/StatusPage.tsx", "3 ", added: "++", removed: "-"),
                    stat("src/alerts.ts     ", "3 ", added: "++", removed: "-"),
                    [.init(text: " 2 files changed, 4 insertions(+), 2 deletions(-)")], [],
                ])),
            .init(delay: 0.08, action: .prompt), .init(delay: 0.32, action: .type("pnpm test")),
            .init(delay: 0.15, action: .submit),
            .init(
                delay: 0.34,
                action: .write([
                    [], passed("Status chart renders the last 24 hours"), passed("A second miss stays quiet"),
                ])),
            .init(
                delay: 0.26,
                action: .write([
                    passed("A third miss pages the team"), [],
                    [.init(text: "19 passed", tone: .success), .init(text: " in 3 suites")], [],
                ])),
            .init(delay: 0.08, action: .prompt),
        ])

    private static func stat(_ path: String, _ count: String, added: String, removed: String) -> SampleTerminal.Line {
        [
            .init(text: " \(path) | \(count)"), .init(text: added, tone: .success),
            .init(text: removed, tone: .failure),
        ]
    }

    private static func passed(_ test: String) -> SampleTerminal.Line {
        [.init(text: "✓ ", tone: .success), .init(text: test)]
    }
}
