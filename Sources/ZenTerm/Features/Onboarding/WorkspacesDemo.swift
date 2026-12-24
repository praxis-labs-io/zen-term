import AppKit

// The workspace step's fixture: four example workspaces on two machines, and where each was left.
struct WorkspacesDemo {
    struct Tab {
        let title: String
        let headers: [PaneHeader.Content]
        var session: SampleSession
    }

    struct Workspace {
        let name: String
        var tabs: [Tab]
    }

    struct Machine {
        let name: String
        let workspaces: [Workspace]
    }

    let machines: [Machine]
    private var workspaces: [Workspace]
    private let machineOf: [Int]
    private(set) var workspace = 0
    private var tabs: [Int]
    private var tourMovesTab = true
    private var visited: Set<Int> = []
    var hasNext: Bool { tourMovesTab || visited.count + 1 < workspaces.count }

    var tab: Int { tabs[workspace] }
    var shown: Workspace { workspaces[workspace] }

    // What the tab on screen has shown so far, and has still to show.
    var session: SampleSession {
        get { shown.tabs[tab].session }
        set { workspaces[workspace].tabs[tab].session = newValue }
    }

    init(machines: [Machine] = Self.examples) {
        self.machines = machines
        workspaces = machines.flatMap(\.workspaces)
        machineOf = machines.enumerated().flatMap { index, machine in machine.workspaces.map { _ in index } }
        tabs = workspaces.map { _ in 0 }
    }

    mutating func finishSession() { session.finish() }

    // Each returns the edge the new panes enter from, or nil when nothing moved. A tab left behind finishes what it was
    // doing, as a program out of sight would. The person's move starts the tour over.
    mutating func selectWorkspace(_ index: Int) -> WindowController.SlideEdge? {
        tourMovesTab = true
        visited.removeAll()
        return moveToWorkspace(index)
    }

    mutating func selectTab(_ index: Int) -> WindowController.SlideEdge? {
        tourMovesTab = true
        visited.removeAll()
        return moveToTab(index)
    }

    mutating func tour() -> WindowController.SlideEdge? {
        defer { tourMovesTab.toggle() }
        if tourMovesTab { return moveToTab(tab == 0 ? 1 : 0) }
        let next = (machineOf[workspace] + 1) % machines.count
        visited.insert(workspace)
        let candidates = workspaces.indices.filter { !visited.contains($0) }
        let destination = candidates.first { machineOf[$0] == next } ?? candidates.first
        return destination.flatMap { moveToWorkspace($0) }
    }

    private mutating func moveToWorkspace(_ index: Int) -> WindowController.SlideEdge? {
        guard index != workspace else { return nil }
        finishSession()
        defer { workspace = index }
        return index > workspace ? .fromBottom : .fromTop
    }

    private mutating func moveToTab(_ index: Int) -> WindowController.SlideEdge? {
        guard index != tab else { return nil }
        finishSession()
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
                headers: [agent("Claude Code", "claude", at: "~/Dev/pulse"), program("pnpm", at: "~/Dev/pulse")],
                session: SampleSession(
                    [
                        .claude(in: "pulse", at: "~/Dev/pulse", suggesting: "Try \"add uptime to the status page\""),
                        SampleTerminal(),
                    ],
                    steps: [
                        .init(delay: 1.1, action: .type("Add uptime to the status page")),
                        .init(delay: 0.25, action: .submit),
                        .init(delay: 0.2, action: .add(.working("Reading src/StatusPage.tsx…"))),
                        .init(
                            delay: 0.55,
                            action: .write([
                                [.init(text: "● Read(src/api/checks.ts)", tone: .strong)],
                                [.init(text: "  Found 30 days of checks", tone: .subtle)],
                            ])),
                        .init(delay: 0.7, action: .openDrawer),
                        .init(delay: 0.5, pane: 1, action: .type("pnpm dev")),
                        .init(delay: 0.2, pane: 1, action: .submit),
                        .init(
                            delay: 0.5, pane: 1,
                            action: .write([
                                [.init(text: "> pulse@0.1.0 dev /Users/sam/Dev/pulse")], [.init(text: "> next dev")],
                            ])),
                        .init(
                            delay: 0.5, pane: 1,
                            action: .write([
                                [], [.init(text: "▲ Next.js 16.1.6", tone: .product), .init(text: " (Turbopack)")],
                                [.init(text: "- Local:         http://localhost:3000")],
                                [.init(text: "- Network:       http://192.0.2.10:3000")],
                                [.init(text: "- Environments:  .env.local")],
                            ])),
                        .init(delay: 0.3, pane: 1, action: .write([[], passed("Starting...")])),
                        .init(
                            delay: 0.4,
                            action: .write([
                                [.init(text: "● Update(src/StatusPage.tsx)", tone: .strong)],
                                [.init(text: "  + <UptimeChart days={30} />", tone: .success)],
                            ])),
                        .init(delay: 0.7, pane: 1, action: .write([passed("Ready in 1108ms")])),
                        .init(delay: 0.7, pane: 1, action: .write([passed("Compiled in 84ms")])),
                        .init(delay: 0.4, action: .add(.reply("Added 30-day uptime to src/StatusPage.tsx."))),
                        .init(delay: 0.6, action: .type("Check the incident feed too.")),
                        .init(delay: 0.2, action: .submit),
                        .init(
                            delay: 0.35, pane: 1,
                            action: .write([
                                request("09:41:05", "/incidents"),
                                [.init(text: "  2 records · 38 ms", tone: .subtle)],
                            ])),
                        .init(delay: 0.45, action: .add(.reply("Two resolved incidents. Uptime is 99.98%."))),
                    ])),
            shell(
                "Tests", at: "~/Dev/pulse", typing: "pnpm test",
                printing: [
                    [.init(text: " RUN  v4.0.2  ~/Dev/pulse", tone: .product)], [],
                    passed("Status chart renders the last 24 hours"),
                    passed("Incident list shows the latest outage"), passed("Alert badge clears on recovery"), [],
                    [.init(text: "18 passed", tone: .success), .init(text: " in 3 suites")], [],
                ]),
            shell(
                "zsh", at: "~/Dev/pulse", typing: "git status --short",
                printing: [
                    [.init(text: " M", tone: .pending), .init(text: " src/StatusPage.tsx")],
                    [.init(text: " M", tone: .pending), .init(text: " src/alerts.ts")],
                ]),
        ])

    private static let docs = Workspace(
        name: "Docs",
        tabs: [
            Tab(
                title: "Alert guide", headers: [agent("Pi", "pi", at: "~/Dev/docs")],
                session: SampleSession(
                    [pi("Document how we send outage alerts.", at: "~/Dev/docs")],
                    steps: [
                        .init(
                            delay: 0.4,
                            action: .write([
                                [.init(text: "● Read(src/alerts.ts)", tone: .strong)],
                                [.init(text: "  threshold = 3", tone: .place)],
                            ])),
                        .init(
                            delay: 0.6, action: .add(.reply("Three misses trigger a page. Recovery resets the count."))),
                        .init(
                            delay: 0.4, action: .write([[.init(text: "+ docs/alerts.md  26 lines", tone: .success)]])),
                        .init(delay: 0.55, action: .add(.reply("Saved the guide to docs/alerts.md."))),
                    ])),
            Tab(
                title: "Preview", headers: [program("npm", at: "~/Dev/docs")],
                session: SampleSession(
                    [
                        running([
                            SampleTerminal.command("npm run docs:dev"), [],
                            [.init(text: "Ready", tone: .success), .init(text: "  http://localhost:4321/alerts")],
                            [.init(text: "Watching docs/alerts.md", tone: .subtle)],
                        ])
                    ],
                    steps: [
                        .init(
                            delay: 0.6,
                            action: .write([[.init(text: "09:42:16  docs/alerts.md changed", tone: .place)]])),
                        .init(delay: 0.55, action: .write([passed("Reloaded docs/alerts.md")])),
                        .init(delay: 0.45, action: .write([request("09:42:17", "/alerts")])),
                    ])),
        ])

    private static let pulseAPI = Workspace(
        name: "Pulse API",
        tabs: [
            Tab(
                title: "API tests",
                headers: [agent("Pi", "pi", at: "~/src/pulse-api"), program("npm", at: "~/src/pulse-api")],
                session: SampleSession(
                    [
                        pi("Test the alert threshold on Linux.", at: "~/src/pulse-api"),
                        SampleTerminal(),
                    ],
                    steps: [
                        .init(delay: 0.5, action: .add(.reply("I'll watch failures and recovery on build-box."))),
                        .init(delay: 0.8, action: .split),
                        .init(delay: 0.5, pane: 1, action: .type("npm run test:watch")),
                        .init(delay: 0.2, pane: 1, action: .submit),
                        .init(
                            delay: 0.3, pane: 1,
                            action: .write([
                                [.init(text: "> vitest --watch tests/api", tone: .subtle)]
                            ])),
                        .init(delay: 0.7, pane: 1, action: .write([passed("Notify on the third failure")])),
                        .init(delay: 0.5, pane: 1, action: .write([passed("Check recovery after an outage")])),
                        .init(
                            delay: 0.4, pane: 1,
                            action: .write([
                                [], [.init(text: "2 passed", tone: .success), .init(text: " on build-box")],
                                [.init(text: "Watching for changes", tone: .subtle)],
                            ])),
                        .init(delay: 0.6, action: .add(.reply("Both API tests pass on build-box."))),
                    ])),
            Tab(
                title: "Server logs", headers: [program("docker", at: "~/src/pulse-api")],
                session: SampleSession(
                    [
                        running([
                            SampleTerminal.command("docker compose logs -f api"), [],
                            request("09:41:01", "/status   "), request("09:41:05", "/incidents"),
                        ])
                    ],
                    steps: [
                        .init(delay: 0.8, action: .write([request("09:41:31", "/status   ")])),
                        .init(delay: 1.1, action: .write([request("09:41:32", "/incidents")])),
                    ])),
            shell(
                "zsh", at: "~/src/pulse-api",
                after: [SampleTerminal.command("hostname"), [.init(text: "build-box")]], typing: "uname -s",
                printing: [[.init(text: "Linux")]]),
        ])

    private static let infrastructure = Workspace(
        name: "Infrastructure",
        tabs: [
            shell(
                "Services", at: "~/src/infrastructure",
                after: [SampleTerminal.command("hostname"), [.init(text: "build-box")]],
                typing: "docker compose ps --services",
                printing: [[.init(text: "api")], [.init(text: "worker")], [.init(text: "postgres")]]),
            Tab(
                title: "Deploy", headers: [agent("Claude Code", "claude", at: "~/src/infrastructure")],
                session: SampleSession(
                    [
                        .claude(
                            in: "infrastructure", at: "~/src/infrastructure",
                            after: [.request("Check staging before we deploy."), .working("Working…")])
                    ],
                    steps: [
                        .init(
                            delay: 0.6, action: .write([SampleTerminal.command("docker compose ps --status running")])),
                        .init(delay: 0.45, action: .write([passed("api"), passed("worker"), passed("postgres")])),
                        .init(delay: 0.45, action: .add(.reply("All three services are healthy. Ready to deploy."))),
                    ])),
        ])

    private static func agent(_ kind: String, _ name: String, at path: String) -> PaneHeader.Content {
        PaneHeader.Content(process: ProcessIcon.forAgent(kind), name: name, path: path)
    }

    private static func program(_ name: String, at path: String) -> PaneHeader.Content {
        PaneHeader.Content(process: ProcessIcon.forProgram(name), name: name, path: path)
    }

    private static func pi(_ request: String, at path: String) -> SampleTerminal {
        SampleTerminal(
            blocks: [.request(request), .working("Working…")],
            composer: SampleTerminal.Composer(status: [.init(text: path, tone: .subtle)]))
    }

    private static func running(_ lines: [SampleTerminal.Line]) -> SampleTerminal {
        SampleTerminal(blocks: [.output(lines)], input: nil)
    }

    private static func shell(
        _ title: String, at path: String, after lines: [SampleTerminal.Line] = [], typing command: String,
        printing output: [SampleTerminal.Line]
    ) -> Tab {
        Tab(
            title: title, headers: [program("zsh", at: path)],
            session: SampleSession(
                [SampleTerminal(blocks: lines.isEmpty ? [] : [.output(lines)])],
                steps: [
                    .init(delay: 0.6, action: .type(command)), .init(delay: 0.25, action: .submit),
                ]
                    + output.enumerated().map { index, line in
                        SampleSession.Step(delay: index == 0 ? 0.4 : 0.16, action: .write([line]))
                    } + [
                        .init(delay: 0.1, action: .prompt)
                    ]))
    }

    private static func passed(_ test: String) -> SampleTerminal.Line {
        [.init(text: "✓ ", tone: .success), .init(text: test)]
    }

    private static func request(_ time: String, _ path: String) -> SampleTerminal.Line {
        [.init(text: time, tone: .subtle), .init(text: "  GET \(path)  "), .init(text: "200", tone: .success)]
    }
}
