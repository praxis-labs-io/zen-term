import Foundation

// The Agents list grouped under each workspace in sidebar order, for one machine or all, and every machine's badge.
enum MachineAgents {
    struct Group: Equatable {
        let place: SidebarAgentItem.Place
        let heading: String
        let items: [SidebarAgentItem]
    }

    // A family keeps its urgency order within its workspace, and its helpers follow it wherever they run.
    static func groups(_ items: [SidebarAgentItem], on machine: String?) -> [Group] {
        grouped(families(items).filter { $0[0].place.machine == machine }) { _ in
            0
        } heading: {
            $0.name
        }
    }

    // Machines keep the tile row's order, and each heading names its machine since no tile has been chosen.
    static func groupsOnEveryMachine(_ items: [SidebarAgentItem], machines: [(id: String?, name: String)]) -> [Group] {
        let rank = { (machine: String?) in machines.firstIndex { $0.id == machine } ?? machines.count }
        let names = Dictionary(machines.map { ($0.id, $0.name) }) { first, _ in first }
        return grouped(families(items)) {
            rank($0.machine)
        } heading: { place in
            "\(names[place.machine] ?? "") · \(place.name)"
        }
    }

    private static func grouped(
        _ families: [[SidebarAgentItem]], rank: (SidebarAgentItem.Place) -> Int,
        heading: (SidebarAgentItem.Place) -> String
    ) -> [Group] {
        var groups: [(place: SidebarAgentItem.Place, items: [SidebarAgentItem])] = []
        for family in families {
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
            let keyA = (rank(a.element.place), a.element.place.order, a.offset)
            let keyB = (rank(b.element.place), b.element.place.order, b.offset)
            return keyA < keyB
        }
        return ordered.map {
            Group(place: $0.element.place, heading: heading($0.element.place), items: $0.element.items)
        }
    }

    // Waiting outranks done, so a machine with both shows the one that needs a person.
    static func badges(_ items: [SidebarAgentItem]) -> [String?: StateDot.State] {
        var badges: [String?: StateDot.State] = [:]
        for family in families(items) {
            let machine = family[0].place.machine
            for item in family where item.showsState {
                switch item.state {
                case .blocked: badges[machine] = .blocked
                case .done where badges[machine] == nil: badges[machine] = .done
                default: break
                }
            }
        }
        return badges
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
