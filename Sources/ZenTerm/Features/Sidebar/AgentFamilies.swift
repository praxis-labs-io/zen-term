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
        var starters: [SurfaceID: SurfaceID] = [:]
        var levels: [SurfaceID: Int] = [:]
        for member in members {
            guard let lineage = startingAgents(of: member, in: agentsByToken, parents: parents) else { continue }
            starters[member.item.id] = lineage[0].item.id
            levels[member.item.id] = lineage.count
        }
        let children = Dictionary(grouping: members.compactMap { member in starters[member.item.id].map { ($0, member) } }) {
            $0.0
        }.mapValues { $0.map(\.1).sorted { $0.position.lexicographicallyPrecedes($1.position) } }
        func subtree(_ member: Member) -> [Member] {
            [member] + (children[member.item.id] ?? []).flatMap(subtree)
        }
        let families = members.filter { $0.isAgent && starters[$0.item.id] == nil }.map(subtree)
        return families.sorted(by: precedes).flatMap { family in
            family.map { member in
                var item = member.item
                let level = levels[item.id] ?? 0
                item.role = member.isAgent ? (level > 0 ? .helper : .agent) : .process
                item.level = level
                return item
            }
        }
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
