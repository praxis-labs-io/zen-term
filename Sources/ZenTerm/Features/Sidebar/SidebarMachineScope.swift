nonisolated enum SidebarMachineScope: Codable, Equatable {
    case all
    case machine(String?)

    func includes(_ id: String?) -> Bool {
        self == .all || self == .machine(id)
    }

    @MainActor func agents(in items: [SidebarAgentItem]) -> [SidebarAgentItem] {
        guard self != .all else { return items }
        return AgentGroups.make(items, machines: []).first { includes($0.machine) }?.items ?? []
    }

    @MainActor func validated(in heads: [SidebarSectionItem]) -> Self {
        guard heads.count > 1, heads.contains(where: { includes($0.machine) && !$0.isOffline }) else {
            return .all
        }
        return self
    }
}
