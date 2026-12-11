#if DEBUG
    import Foundation

    // ZENTERM_FAKE_MACHINES=n adds n machines, each with workspaces and agents, to the sidebar alone.
    // They exist only to show the tile row in a dev build: their rows are labels and their agents jump nowhere.
    enum SidebarFakeMachines {
        private struct Fake {
            let name: String
            let workspaces: [String]
            let agents: [(title: String, workspace: Int, state: AttentionTone, helpers: [String])]
        }

        private static let fakes: [Fake] = [
            Fake(
                name: "omakase-air", workspaces: ["Field Notes", "Photo Library"],
                agents: [
                    ("Sync the photo library", 1, .blocked, []),
                    ("Tag last week's notes", 0, .working, ["review"]),
                ]),
            Fake(
                name: "build-box", workspaces: ["Server Builds", "Nightly Bench", "Release Scripts"],
                agents: [
                    ("Bisect the slow build", 0, .working, ["tests", "bench"]),
                    ("Rerun the nightly bench", 1, .idle, []),
                ]),
            Fake(
                name: "studio", workspaces: ["Sketches", "Renders"],
                agents: [("Export the hero renders", 1, .done, [])]),
            Fake(name: "nightly-sync", workspaces: ["Backups"], agents: [("Verify the backup set", 0, .working, [])]),
            Fake(name: "pi-lab", workspaces: ["Sensors"], agents: []),
            Fake(
                name: "staging", workspaces: ["Staging API", "Seed data"],
                agents: [("Seed the demo data", 1, .idle, [])]),
            Fake(name: "test-box", workspaces: ["Flaky Tests"], agents: [("Chase the flaky test", 0, .blocked, [])]),
            Fake(name: "render-farm", workspaces: ["Queue"], agents: []),
            Fake(name: "archive", workspaces: ["Old Projects"], agents: []),
        ]

        private static var requested: Int {
            Int(ProcessInfo.processInfo.environment["ZENTERM_FAKE_MACHINES"] ?? "").map { min(max(0, $0), fakes.count) }
                ?? 0
        }

        private static var active: ArraySlice<Fake> { fakes.prefix(requested) }

        private static func id(_ fake: Fake) -> String { "fake-\(fake.name)" }

        static func adding(to heads: [SidebarSectionItem]) -> [SidebarSectionItem] {
            guard !active.isEmpty else { return heads }
            let real =
                heads.count == 1 && heads[0].machine == nil
                ? [
                    SidebarSectionItem(
                        machine: nil, title: SidebarSectionItem.thisMacName, foldKey: nil, isFolded: false,
                        state: nil, addsWorkspace: true, notice: nil, action: nil, rows: [])
                ] : heads
            return real
                + active.map { fake in
                    SidebarSectionItem(
                        machine: id(fake), title: fake.name, foldKey: nil, isFolded: false, state: nil,
                        addsWorkspace: false, notice: nil, action: nil, rows: [])
                }
        }

        static func rows(on machine: String?) -> [SidebarRowItem]? {
            guard let fake = active.first(where: { id($0) == machine }) else { return nil }
            return fake.workspaces.enumerated().map { index, name in
                SidebarRowItem(
                    id: .ghost("/fake/\(fake.name)/\(name)", machine: id(fake)), variant: .leading(.workspace),
                    name: name, detail: "main", number: nil, isActive: index == 0, makesWorktrees: false)
            }
        }

        static var agents: [SidebarAgentItem] {
            var raw = -1000
            var items: [SidebarAgentItem] = []
            for fake in active {
                for agent in fake.agents {
                    raw -= 1
                    let place = SidebarAgentItem.Place(
                        name: fake.workspaces[agent.workspace], order: agent.workspace, machine: id(fake))
                    var item = SidebarAgentItem(
                        id: SurfaceID(raw: raw), state: agent.state, summary: agent.title, detail: place.name,
                        message: nil)
                    item.process = ProcessIcon.forAgent("claude")
                    item.place = place
                    items.append(item)
                    for helper in agent.helpers {
                        raw -= 1
                        var row = SidebarAgentItem(
                            id: SurfaceID(raw: raw), state: .working, summary: helper, detail: "", message: nil)
                        row.role = .helper
                        row.level = 1
                        row.process = ProcessIcon.forAgent("claude")
                        row.place = place
                        items.append(row)
                    }
                }
            }
            return items
        }
    }
#endif
