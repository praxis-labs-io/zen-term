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

    // Returning to a picked machine removes rows, so it waits for a dial to succeed and for the sidebar to be out of use.
    @MainActor func shown(after current: Self, in heads: [SidebarSectionItem], isSidebarInUse: Bool) -> Self {
        guard heads.count > 1, let head = heads.first(where: { self == .machine($0.machine) }), !head.isOffline
        else { return .all }
        guard current != self else { return self }
        return head.state != .connecting && !isSidebarInUse ? self : .all
    }
}
