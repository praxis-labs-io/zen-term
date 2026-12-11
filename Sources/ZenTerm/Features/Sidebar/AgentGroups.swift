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

    // One list across machines, each family placed by its most urgent member, with each agent row's second line
    // naming its machine. The sort is stable, so families already in urgency order keep it.
    static func prioritized(
        _ items: [SidebarAgentItem], machines: [(id: String?, name: String)]
    ) -> [SidebarAgentItem] {
        let names = Dictionary(machines.map { ($0.id, $0.name) }) { first, _ in first }
        let rank = { (family: [SidebarAgentItem]) in family.map(\.state.rank).min() ?? Int.max }
        let ordered = families(items).enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .flatMap(\.element)
        return ordered.map { item in
            guard item.role == .agent else { return item }
            var named = item
            named.detail = placeTitle(item.place, names: names)
            return named
        }
    }

    // A place named with its machine, where more than one machine shares the list.
    static func placeTitle(_ place: SidebarAgentItem.Place, names: [String?: String]) -> String {
        [place.name, names[place.machine]].compactMap { $0 }.joined(separator: " · ")
    }

    static func hiding(_ machines: Set<String?>, in items: [SidebarAgentItem]) -> [SidebarAgentItem] {
        families(items).filter { !machines.contains($0[0].place.machine) }.flatMap(\.self)
    }

    // A helper standing alone becomes an agent row, so its second line names where it runs.
    static func filtered(
        _ items: [SidebarAgentItem], states: Set<AttentionTone>, processes: Bool
    ) -> [SidebarAgentItem] {
        var starters: [(level: Int, item: SidebarAgentItem)] = []
        var kept: [SidebarAgentItem] = []
        for item in items {
            while let last = starters.last, last.level >= item.level { starters.removeLast() }
            let isProcess = item.role == .process
            guard isProcess ? processes && !starters.isEmpty : states.contains(item.state) else { continue }
            var shown = item
            shown.level = starters.last.map { $0.item.level + 1 } ?? 0
            if !isProcess { shown.role = shown.level == 0 ? .agent : .helper }
            shown.startedBy = shown.level > 1 ? starters.last?.item.summary : nil
            kept.append(shown)
            if !isProcess { starters.append((item.level, shown)) }
        }
        return kept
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
