import AppKit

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

        var title: String {
            switch self {
            case .lazygit: ToolsDemo.lazygit.title
            case .scratch: ToolFloat.scratch.title
            case .dock: "Dock Tool"
            }
        }
    }

    // What is on screen over and beside the conversation.
    struct Place: Equatable {
        var float: Tool?
        var isDocked = false
    }

    private(set) var place = Place(float: .lazygit)
    // The last thing shown, which stays chosen while its float is minimized.
    private(set) var choice = Choice.lazygit
    private(set) var running: Set<Tool> = []
    private(set) var file = 0
    var conversation = Self.asked
    var scratch = Self.newShell

    // The agent writes the last file while the person watches.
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

    // Ends the program, so it starts over the next time it opens.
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
    }

    mutating func selectFile(_ index: Int) {
        if files.indices.contains(index) { file = index }
    }

    mutating func markRunning() {
        if let float = place.float { running.insert(float) }
        if place.isDocked { running.insert(.scratch) }
    }
}

extension ToolsDemo {
    static let project = "~/Dev/pulse"

    // An example of a tool someone adds in Settings. ZenTerm does not ship it.
    static let lazygit = ToolFloat(
        id: "lazygit", order: 1, title: "lazygit", icon: "git", command: "lazygit", dir: nil, widthFraction: 0.88,
        heightFraction: 0.82, requiresGitRepo: true, persist: .directory,
        toggle: Chord(command: true, shift: true, key: "l"))

    static let claude = PaneHeader.Content(
        process: ProcessIcon.forAgent("Claude Code"), name: "claude", path: project)
    static let shell = PaneHeader.Content(process: ProcessIcon.forProgram("zsh"), name: "zsh", path: project)
    static let lazygitHeader = PaneHeader.Content(
        process: ProcessIcon.forProgram(lazygit.command), name: lazygit.title)

    private static let asked = SampleSession(
        [
            .claude(
                in: "pulse", at: project,
                after: [.request("Add the uptime chart and test the alert rules."), .working("Working…")])
        ],
        steps: [
            .init(delay: 1.4, action: .add(.reply("The chart is in place. Next, a test for brief outages."))),
            .init(delay: 0.3, action: .add(.working("Writing tests/alerts.test.ts…"))),
            .init(delay: 2.2, action: .add(.reply("Added the test. A brief outage no longer pages the team."))),
        ])

    private static let newShell = SampleSession(
        [SampleTerminal()],
        steps: [
            .init(delay: 0.7, action: .type("git diff --stat")), .init(delay: 0.25, action: .submit),
            .init(
                delay: 0.4,
                action: .write([
                    stat("src/StatusPage.tsx", "3 ", added: "++", removed: "-"),
                    stat("src/alerts.ts     ", "3 ", added: "++", removed: "-"),
                    [.init(text: " 2 files changed, 4 insertions(+), 2 deletions(-)")], [],
                ])),
            .init(delay: 0.1, action: .prompt), .init(delay: 0.9, action: .type("pnpm test")),
            .init(delay: 0.25, action: .submit),
            .init(
                delay: 0.9,
                action: .write([
                    [], passed("Status chart renders the last 24 hours"), passed("A second miss stays quiet"),
                ])),
            .init(
                delay: 0.5,
                action: .write([
                    passed("A third miss pages the team"), [],
                    [.init(text: "19 passed", tone: .success), .init(text: " in 3 suites")], [],
                ])),
            .init(delay: 0.1, action: .prompt),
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
