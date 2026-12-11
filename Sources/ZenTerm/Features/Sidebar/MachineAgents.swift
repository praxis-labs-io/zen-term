import Foundation

// One machine's Agents list, grouped under each workspace in sidebar order, and every machine's tile badge.
enum MachineAgents {
    struct Group: Equatable {
        let place: SidebarAgentItem.Place
        let items: [SidebarAgentItem]
    }

    // A family keeps its urgency order within its workspace, and its helpers follow it wherever they run.
    static func groups(_ items: [SidebarAgentItem], on machine: String?) -> [Group] {
        var groups: [(place: SidebarAgentItem.Place, items: [SidebarAgentItem])] = []
        for family in families(items) where family[0].place.machine == machine {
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
            a.element.place.order != b.element.place.order
                ? a.element.place.order < b.element.place.order : a.offset < b.offset
        }
        return ordered.map { Group(place: $0.element.place, items: $0.element.items) }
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
