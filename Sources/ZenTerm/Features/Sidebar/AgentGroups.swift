import Foundation

// The Agents list grouped under each workspace, machines in sidebar order and workspaces in sidebar order within each.
enum AgentGroups {
    struct Group: Equatable {
        let place: SidebarAgentItem.Place
        let heading: String
        let items: [SidebarAgentItem]
    }

    // A family keeps its urgency order within its workspace, and its helpers follow it wherever they run. A heading
    // names its machine only while there is more than one.
    static func make(_ items: [SidebarAgentItem], machines: [(id: String?, name: String)]) -> [Group] {
        let rank = { (machine: String?) in machines.firstIndex { $0.id == machine } ?? machines.count }
        let names = Dictionary(machines.map { ($0.id, $0.name) }) { first, _ in first }
        var groups: [(place: SidebarAgentItem.Place, items: [SidebarAgentItem])] = []
        for family in families(items) {
            let place = family[0].place
            let rows = family.map { item in
                var item = item
                if item.role == .agent { item.detail = item.agentLabel ?? "" }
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
            let place = entry.element.place
            let machine = machines.count > 1 ? names[place.machine] : nil
            return Group(
                place: place, heading: machine.map { "\(place.name) · \($0)" } ?? place.name,
                items: entry.element.items)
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
