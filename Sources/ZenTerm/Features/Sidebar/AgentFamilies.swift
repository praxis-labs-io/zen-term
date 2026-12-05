import Foundation

// The Agents list's order: each agent, then every pane under it as a tree, most urgent family first.
enum AgentFamilies {
    struct Member {
        var item: SidebarAgentItem
        let since: Date?
        let position: [Int]
        let token: Int?
        let parent: Int?
        let isAgent: Bool
    }

    // `parents` holds every live pane's parent, rows or not, so ownership passes through any pane.
    static func arrange(_ members: [Member], parents: [Int: Int]) -> [SidebarAgentItem] {
        let agentsByToken = Dictionary(
            members.filter(\.isAgent).compactMap { member in member.token.map { ($0, member) } },
            uniquingKeysWith: { first, _ in first })
        var starters: [SurfaceID: Member] = [:]
        for member in members {
            guard let lineage = startingAgents(of: member, in: agentsByToken, parents: parents) else { continue }
            starters[member.item.id] = lineage[0]
        }
        let children = Dictionary(
            grouping: members.compactMap { member in starters[member.item.id].map { ($0, member) } }
        ) {
            $0.0.item.id
        }.mapValues { $0.map(\.1).sorted { $0.position.lexicographicallyPrecedes($1.position) } }
        func subtree(_ member: Member, level: Int) -> [Member] {
            var member = member
            member.item.level = level
            member.item.role = member.isAgent ? (level > 0 ? .helper : .agent) : .process
            member.item.startedBy = level > 1 ? starters[member.item.id]?.item.summary : nil
            return [member] + (children[member.item.id] ?? []).flatMap { subtree($0, level: level + 1) }
        }
        let families = members.filter { $0.isAgent && starters[$0.item.id] == nil }.map { subtree($0, level: 0) }
        return families.sorted(by: precedes).flatMap { $0.map(\.item) }
    }

    // Splits an arranged list back into its families: each top-level agent and the rows nested under it.
    static func families(of items: [SidebarAgentItem]) -> [[SidebarAgentItem]] {
        var families: [[SidebarAgentItem]] = []
        for item in items {
            if item.role == .agent || families.isEmpty {
                families.append([item])
            } else {
                families[families.count - 1].append(item)
            }
        }
        return families
    }

    struct PlaceGroup: Equatable {
        let place: SidebarAgentItem.Place
        let items: [SidebarAgentItem]
    }

    // Places keep the sidebar's order, so a group never moves when one of its agents changes state.
    static func grouped(_ families: [[SidebarAgentItem]]) -> [PlaceGroup] {
        var places: [SidebarAgentItem.Place] = []
        var members: [SidebarAgentItem.Place: [SidebarAgentItem]] = [:]
        for family in families {
            let place = family[0].place
            if members[place] == nil { places.append(place) }
            members[place, default: []] += family
        }
        let ordered = places.enumerated().sorted { a, b in
            a.element.order != b.element.order ? a.element.order < b.element.order : a.offset < b.offset
        }.map(\.element)
        return ordered.map { PlaceGroup(place: $0, items: members[$0] ?? []) }
    }

    private static func startingAgents(of member: Member, in agents: [Int: Member], parents: [Int: Int]) -> [Member]? {
        var lineage: [Member] = []
        var seen = Set(member.token.map { [$0] } ?? [])
        var next = member.parent
        while let token = next, seen.insert(token).inserted {
            if let agent = agents[token] { lineage.append(agent) }
            next = parents[token]
        }
        if next != nil, next == member.token { return nil }
        return lineage.isEmpty ? nil : lineage
    }

    private static func precedes(_ a: [Member], _ b: [Member]) -> Bool {
        let (rankA, sinceA) = urgency(a)
        let (rankB, sinceB) = urgency(b)
        if rankA != rankB { return rankA < rankB }
        if rankA == AttentionTone.blocked.rank, sinceA != sinceB {
            return (sinceA ?? .distantFuture) < (sinceB ?? .distantFuture)
        }
        return a[0].position.lexicographicallyPrecedes(b[0].position)
    }

    private static func urgency(_ family: [Member]) -> (rank: Int, since: Date?) {
        let rank = family.map(\.item.state.rank).min() ?? AttentionTone.idle.rank
        let since = family.filter { $0.item.state.rank == rank && $0.item.state.isWaiting }.compactMap(\.since).min()
        return (rank, since)
    }
}
