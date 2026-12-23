import AppKit

// The workspace step's fixture: four example workspaces on two machines, and where each was left.
struct WorkspacesDemo {
    struct Pane {
        let header: PaneHeader.Content
        let blocks: [SampleTranscript.Block]
        var composer: String?
    }

    struct Tab {
        let title: String
        let panes: [Pane]
    }

    struct Workspace {
        let name: String
        let tabs: [Tab]
    }

    struct Machine {
        let name: String
        let workspaces: [Workspace]
    }

    let machines: [Machine]
    private let workspaces: [Workspace]
    private let machineOf: [Int]
    private(set) var workspace = 0
    private var tabs: [Int]
    private var tourMovesTab = true

    var tab: Int { tabs[workspace] }
    var shown: Workspace { workspaces[workspace] }

    init(machines: [Machine] = Self.examples) {
        self.machines = machines
        workspaces = machines.flatMap(\.workspaces)
        machineOf = machines.enumerated().flatMap { index, machine in machine.workspaces.map { _ in index } }
        tabs = workspaces.map { _ in 0 }
    }

    // Each returns the edge the new panes enter from, or nil when nothing moved. The person's move starts the tour over.
    mutating func selectWorkspace(_ index: Int) -> WindowController.SlideEdge? {
        tourMovesTab = true
        return moveToWorkspace(index)
    }

    mutating func selectTab(_ index: Int) -> WindowController.SlideEdge? {
        tourMovesTab = true
        return moveToTab(index)
    }

    mutating func tour() -> WindowController.SlideEdge? {
        defer { tourMovesTab.toggle() }
        if tourMovesTab { return moveToTab(tab == 0 ? 1 : 0) }
        let next = (machineOf[workspace] + 1) % machines.count
        return machineOf.firstIndex(of: next).flatMap { moveToWorkspace($0) }
    }

    private mutating func moveToWorkspace(_ index: Int) -> WindowController.SlideEdge? {
        guard index != workspace else { return nil }
        defer { workspace = index }
        return index > workspace ? .fromBottom : .fromTop
    }

    private mutating func moveToTab(_ index: Int) -> WindowController.SlideEdge? {
        guard index != tab else { return nil }
        defer { tabs[workspace] = index }
        return index > tab ? .fromRight : .fromLeft
    }
}

extension WorkspacesDemo {
    static let examples = [
        Machine(name: "This Mac", workspaces: [pulse, docs]),
        Machine(name: "build-box", workspaces: [pulseAPI, infrastructure]),
    ]

    private static let pulse = Workspace(
        name: "Pulse",
        tabs: [
            Tab(
                title: "Status page",
                panes: [
                    agent(
                        "Claude Code", "Start the status page.", "Preview ready at localhost:5173.", at: "~/Dev/pulse"),
                    terminal(
                        "npm", at: "~/Dev/pulse",
                        [
                            SampleTranscript.command("npm run dev"),
                            [.init(text: "Ready", tone: .success), .init(text: "  http://localhost:5173")],
                        ]),
                ]),
            Tab(
                title: "Tests",
                panes: [
                    terminal(
                        "zsh", at: "~/Dev/pulse",
                        [
                            SampleTranscript.command("npm test"), [],
                            passed("Status chart renders the last 24 hours"),
                            passed("Incident list shows the latest outage"),
                            passed("Alert badge clears on recovery"), [],
                            [.init(text: "18 passed", tone: .success), .init(text: " in 3 suites")], [],
                            SampleTranscript.waiting,
                        ])
                ]),
            Tab(
                title: "zsh",
                panes: [
                    terminal(
                        "zsh", at: "~/Dev/pulse",
                        [
                            SampleTranscript.command("git status --short"),
                            [.init(text: " M", tone: .pending), .init(text: " src/StatusPage.tsx")],
                            [.init(text: " M", tone: .pending), .init(text: " src/alerts.ts")], [],
                            SampleTranscript.waiting,
                        ])
                ]),
        ])

    private static let docs = Workspace(
        name: "Docs",
        tabs: [
            Tab(
                title: "Alert guide",
                panes: [
                    agent(
                        "Pi", "Document how we send outage alerts.", "Saved the guide to docs/alerts.md.",
                        at: "~/Dev/docs")
                ]),
            Tab(
                title: "Preview",
                panes: [
                    terminal(
                        "npm", at: "~/Dev/docs",
                        [
                            SampleTranscript.command("npm run docs:dev"), [],
                            [.init(text: "Ready", tone: .success), .init(text: "  http://localhost:4321/alerts")],
                            [.init(text: "Watching docs/alerts.md", tone: .subtle)],
                        ])
                ]),
        ])

    private static let pulseAPI = Workspace(
        name: "Pulse API",
        tabs: [
            Tab(
                title: "API tests",
                panes: [
                    agent("Pi", "Run the API tests.", "Running on build-box.", at: "~/src/pulse-api"),
                    terminal(
                        "npm", at: "~/src/pulse-api",
                        [
                            SampleTranscript.command("npm test"),
                            passed("Notify on the third failure"),
                            [.init(text: "◌ ", tone: .pending), .init(text: "Check recovery after an outage")],
                        ]),
                ]),
            Tab(
                title: "Server logs",
                panes: [
                    terminal(
                        "docker", at: "~/src/pulse-api",
                        [
                            SampleTranscript.command("docker compose logs -f api"), [],
                            request("09:41:01", "/status   "), request("09:41:05", "/incidents"),
                            request("09:41:31", "/status   "),
                        ])
                ]),
            Tab(
                title: "zsh",
                panes: [
                    terminal(
                        "zsh", at: "~/src/pulse-api",
                        [
                            SampleTranscript.command("hostname"), [.init(text: "build-box")],
                            SampleTranscript.command("uname -s"), [.init(text: "Linux")], [], SampleTranscript.waiting,
                        ])
                ]),
        ])

    private static let infrastructure = Workspace(
        name: "Infrastructure",
        tabs: [
            Tab(
                title: "Services",
                panes: [
                    terminal(
                        "zsh", at: "~/src/infrastructure",
                        [
                            SampleTranscript.command("hostname"), [.init(text: "build-box")], [],
                            SampleTranscript.command("docker compose ps --services"), [.init(text: "api")],
                            [.init(text: "worker")], [.init(text: "postgres")], [], SampleTranscript.waiting,
                        ])
                ]),
            Tab(
                title: "Deploy",
                panes: [
                    agent(
                        "Claude Code", "Check staging before we deploy.", "All checks passed. Ready to deploy.",
                        at: "~/src/infrastructure")
                ]),
        ])

    private static func agent(_ name: String, _ request: String, _ reply: String, at path: String) -> Pane {
        Pane(
            header: PaneHeader.Content(process: ProcessIcon.forAgent(name), name: name, path: path),
            blocks: [.request(request), .reply(reply)], composer: path)
    }

    private static func terminal(_ program: String, at path: String, _ lines: [SampleTranscript.Line]) -> Pane {
        Pane(
            header: PaneHeader.Content(process: ProcessIcon.forProgram(program), name: program, path: path),
            blocks: [.output(lines)])
    }

    private static func passed(_ test: String) -> SampleTranscript.Line {
        [.init(text: "✓ ", tone: .success), .init(text: test)]
    }

    private static func request(_ time: String, _ path: String) -> SampleTranscript.Line {
        [.init(text: time, tone: .subtle), .init(text: "  GET \(path)  "), .init(text: "200", tone: .success)]
    }
}
