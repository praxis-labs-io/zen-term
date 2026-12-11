import Foundation

// The Agents list grouped under each workspace, machines in sidebar order and workspaces in sidebar order within each.
enum AgentGroups {
    struct Group: Equatable {
        let place: SidebarAgentItem.Place
        let items: [SidebarAgentItem]
    }

    // A family keeps its urgency order within its workspace, and its helpers follow it wherever they run. An agent off
    // the active workspace's machine names that machine on its second line.
    static func make(
        _ items: [SidebarAgentItem], machines: [(id: String?, name: String)], activeMachine: String?
    ) -> [Group] {
        let rank = { (machine: String?) in machines.firstIndex { $0.id == machine } ?? machines.count }
        let names = Dictionary(machines.map { ($0.id, $0.name) }) { first, _ in first }
        var groups: [(place: SidebarAgentItem.Place, items: [SidebarAgentItem])] = []
        for family in families(items) {
            let place = family[0].place
            let rows = family.map { item in
                var item = item
                if item.role == .agent {
                    let elsewhere = item.place.machine == activeMachine ? nil : names[item.place.machine]
                    item.detail = detail(label: item.agentLabel, elsewhere: elsewhere)
                }
                return item
            }
            if let index = groups.firstIndex(where: { $0.place == place }) {
                groups[index].items += rows
            } else {
                groups.append((place, rows))
            }
        }
        let ordered = groups.enumerated().sorted { a, b in
            (rank(a.element.place.machine), a.element.place.order, a.offset)
                < (rank(b.element.place.machine), b.element.place.order, b.offset)
        }
        return ordered.map { entry in
            Group(place: entry.element.place, items: entry.element.items)
        }
    }

    private static func detail(label: String?, elsewhere machine: String?) -> String {
        switch (label, machine) {
        case (let label?, let machine?): return "\(label) on \(machine)"
        case (let label?, nil): return label
        case (nil, let machine?): return machine
        case (nil, nil): return ""
        }
    }

    private static func families(_ items: [SidebarAgentItem]) -> [[SidebarAgentItem]] {
        var families: [[SidebarAgentItem]] = []
        for item in items {
            if item.level == 0 || families.isEmpty {
                families.append([item])
            } else {
                families[families.count - 1].append(item)
            }
        }
        return families
    }
}
