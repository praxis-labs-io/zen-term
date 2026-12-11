import Foundation

// The Agents list grouped by machine in sidebar order, each machine's agents keeping their urgency order.
enum AgentGroups {
    struct Group: Equatable {
        // Nil is this Mac.
        let machine: String?
        // Nil while there is only one machine, so the list reads as it did before machines.
        let heading: String?
        let items: [SidebarAgentItem]
    }

    // A family keeps its place in the urgency order, and its helpers follow it wherever they run.
    static func make(_ items: [SidebarAgentItem], machines: [(id: String?, name: String)]) -> [Group] {
        let rank = { (machine: String?) in machines.firstIndex { $0.id == machine } ?? machines.count }
        let names = Dictionary(machines.map { ($0.id, $0.name) }) { first, _ in first }
        var groups: [(machine: String?, items: [SidebarAgentItem])] = []
        for family in families(items) {
            let machine = family[0].place.machine
            if let index = groups.firstIndex(where: { $0.machine == machine }) {
                groups[index].items += family
            } else {
                groups.append((machine, family))
            }
        }
        let ordered = groups.enumerated().sorted { a, b in
            (rank(a.element.machine), a.offset) < (rank(b.element.machine), b.offset)
        }
        return ordered.map { entry in
            Group(
                machine: entry.element.machine,
                heading: machines.count > 1 ? names[entry.element.machine] : nil,
                items: entry.element.items)
        }
    }

    // The list with Working Agents unchecked: only the agents and helpers waiting on you. A helper stands alone as an agent row, so its second
    // line names where it runs.
    static func waiting(_ items: [SidebarAgentItem]) -> [SidebarAgentItem] {
        items.filter { $0.role != .process && $0.state.isWaiting }.map { item in
            var item = item
            item.level = 0
            item.role = .agent
            return item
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
