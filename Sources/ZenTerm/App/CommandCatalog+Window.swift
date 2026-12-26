extension CommandCatalog {
    @MainActor
    static func commands(for window: WindowController) -> [PaletteCommand] {
        let listed = commands(
            tabCount: window.activeTabIDs.count,
            workspaceCount: window.workspacesCoordinator.navigableWorkspaces().count,
            keepAwakeIsOn: window.keepAwake?.isOn ?? false,
            agentsWorking: (window.keepAwake?.activeCount ?? 0) > 0,
            machines: window.machineActions?() == nil ? nil : window.listMachines?())
        guard window.machines.isOnEmptyMachine else { return listed }
        return listed.filter { $0.chord?.worksOnEmptyMachine ?? true }
    }
}
