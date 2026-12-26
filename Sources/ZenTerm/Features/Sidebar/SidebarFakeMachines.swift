import WorktreeKit

#if DEBUG
    import Foundation
    import TerminalKit

    // ZENTERM_FAKE_MACHINES=n adds n machines, each with workspaces, agents, helpers and their processes, to the
    // sidebar, the agent picker and the workspace picker. They exist only to fill those lists in a dev build: their
    // rows are labels and jump nowhere.
    enum SidebarFakeMachines {
        // An agent or helper runs `agent`; a process runs `program` and has no children.
        private struct Pane {
            let title: String
            var agent: String?
            var program: String?
            var state: AttentionTone = .working
            var children: [Pane] = []

            var states: Set<AttentionTone> { children.reduce(into: [state]) { $0.formUnion($1.states) } }
        }

        private struct Fake {
            let name: String
            let workspaces: [String]
            let agents: [(workspace: Int, pane: Pane)]
        }

        private static func agent(
            _ title: String, _ agent: String, _ state: AttentionTone = .working, _ children: [Pane] = []
        ) -> Pane {
            Pane(title: title, agent: agent, state: state, children: children)
        }

        private static func process(_ title: String, _ program: String) -> Pane {
            Pane(title: title, program: program, state: .idle)
        }

        private static let fakes: [Fake] = [
            Fake(name: "empty-desk", workspaces: [], agents: []),
            Fake(
                name: "omakase-air", workspaces: ["Field Notes", "Photo Library"],
                agents: [
                    (1, agent("Sync the photo library", "claude", .blocked, [process("rsync photos", "rsync")])),
                    (
                        0,
                        agent(
                            "Tag last week's notes", "codex", .working,
                            [agent("Review the tags", "claude", .working, [process("notes index", "node")])])
                    ),
                    (0, agent("Draft the trip summary", "claude", .done)),
                ]),
            Fake(
                name: "build-box", workspaces: ["Server Builds", "Nightly Bench", "Release Scripts"],
                agents: [
                    (
                        0,
                        agent(
                            "Bisect the slow build", "claude", .working,
                            [
                                agent(
                                    "Run the test shard", "claude", .working,
                                    [process("swift test", "swift"), process("log tail", "tail")]),
                                agent("Profile the linker", "codex", .blocked, [process("instruments", "xctrace")]),
                                process("build watcher", "make"),
                            ])
                    ),
                    (1, agent("Rerun the nightly bench", "gemini", .idle, [process("bench server", "go")])),
                    (
                        2,
                        agent(
                            "Cut the release notes", "claude", .blocked,
                            [agent("Collect merged PRs", "claude", .done, [process("gh pr list", "gh")])])
                    ),
                ]),
            Fake(
                name: "studio", workspaces: ["Sketches", "Renders"],
                agents: [
                    (1, agent("Export the hero renders", "claude", .done, [process("render queue", "python3")])),
                    (
                        0,
                        agent(
                            "Clean up the sketch layers", "codex", .working,
                            [agent("Rename the layers", "claude", .working)])
                    ),
                ]),
            Fake(
                name: "nightly-sync", workspaces: ["Backups"],
                agents: [(0, agent("Verify the backup set", "claude", .working, [process("restic check", "restic")]))]),
            Fake(name: "pi-lab", workspaces: ["Sensors"], agents: []),
            Fake(
                name: "staging", workspaces: ["Staging API", "Seed data"],
                agents: [(1, agent("Seed the demo data", "claude", .idle, [process("dev server", "bun")]))]),
            Fake(
                name: "test-box", workspaces: ["Flaky Tests"],
                agents: [(0, agent("Chase the flaky test", "claude", .blocked))]),
            Fake(name: "render-farm", workspaces: ["Queue"], agents: []),
            Fake(name: "archive", workspaces: ["Old Projects"], agents: []),
        ]

        private static var requested: Int {
            Int(ProcessInfo.processInfo.environment["ZENTERM_FAKE_MACHINES"] ?? "").map { min(max(0, $0), fakes.count) }
                ?? 0
        }

        private static var active: ArraySlice<Fake> { fakes.prefix(requested) }

        // Past every real workspace's position, so the agent picker lists fake places after the real ones.
        private static let placeOrderBase = Int.max / 2
        private static let workspaceStride = fakes.map(\.workspaces.count).max() ?? 1

        private static func id(_ fake: Fake) -> String { "fake-\(fake.name)" }

        static func adding(to heads: [SidebarSectionItem]) -> [SidebarSectionItem] {
            guard !active.isEmpty else { return heads }
            let real =
                heads.count == 1 && heads[0].machine == nil
                ? [
                    SidebarSectionItem(
                        machine: nil, title: SidebarSectionItem.thisMacName, foldKey: SidebarFolds.thisMac,
                        isFolded: SidebarFolds.shared.isFolded(SidebarFolds.thisMac, state: nil),
                        state: nil, addsWorkspace: true, notice: nil, action: nil, rows: [])
                ] : heads
            return real
                + active.map { fake in
                    SidebarSectionItem(
                        machine: id(fake), title: fake.name, foldKey: id(fake),
                        isFolded: SidebarFolds.shared.isFolded(id(fake), state: nil), state: nil,
                        addsWorkspace: false, notice: nil, action: nil, rows: [])
                }
        }

        // A fake named like a real machine is left out, so the pickers never mistake one for the other.
        static func machines(besides real: [TerminalKit.Machine]) -> [TerminalKit.Machine] {
            active.filter { fake in !real.contains { $0.name == fake.name } }
                .map { TerminalKit.Machine(id: id($0), name: $0.name, state: .connected) }
        }

        static func isFake(machine: String?) -> Bool { active.contains { id($0) == machine } }

        static func workspaces(on machine: String) -> [Workspace]? {
            guard let fake = active.first(where: { id($0) == machine }) else { return nil }
            return fake.workspaces.map {
                Workspace(title: $0, path: URL(fileURLWithPath: "/fake/\(fake.name)/\($0)"), tabs: [], env: [:])
            }
        }

        static func rows(on machine: String?) -> [SidebarRowItem]? {
            guard let fake = active.first(where: { id($0) == machine }) else { return nil }
            return fake.workspaces.enumerated().map { index, name in
                let states = fake.agents.filter { $0.workspace == index }.map(\.pane.states)
                return SidebarRowItem(
                    id: .ghost("/fake/\(fake.name)/\(name)", machine: id(fake)), variant: .leading(.workspace),
                    name: name, detail: nil, number: nil, isActive: false, actions: [],
                    agentState: [.blocked, .done].first { state in states.contains { $0.contains(state) } })
            }
        }

        static var agents: [SidebarAgentItem] {
            var raw = -1000
            var items: [SidebarAgentItem] = []
            func add(_ pane: Pane, level: Int, place: SidebarAgentItem.Place) {
                raw -= 1
                let label = pane.agent.flatMap { $0 == "claude" ? nil : $0 }
                var item = SidebarAgentItem(
                    id: SurfaceID(raw: raw), state: pane.state, summary: pane.title,
                    detail: place.name, message: nil)
                if let agent = pane.agent {
                    item.process = ProcessIcon.forAgent(agent)
                    item.agentLabel = label
                    item.role = level == 0 ? .agent : .helper
                } else {
                    item.process = ProcessIcon.forProgram(pane.program)
                    item.role = .process
                }
                item.level = level
                item.place = place
                items.append(item)
                for child in pane.children { add(child, level: level + 1, place: place) }
            }
            for (rank, fake) in active.enumerated() {
                for (workspace, pane) in fake.agents {
                    add(
                        pane, level: 0,
                        place: SidebarAgentItem.Place(
                            name: fake.workspaces[workspace],
                            order: placeOrderBase + rank * workspaceStride + workspace,
                            machine: id(fake)))
                }
            }
            return items
        }
    }
#endif
