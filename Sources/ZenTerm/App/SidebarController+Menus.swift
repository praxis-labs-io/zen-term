extension SidebarController {
    func bindMenus(to window: WindowController) {
        onFoldsChanged = { [weak window] in window?.workspacesCoordinator.foldsChanged() }
        onAddOnMachine = { [weak window] machine in
            guard let workspaces = window?.workspacesCoordinator else { return }
            guard let machine else { return workspaces.openWorkspaceOnThisMac() }
            workspaces.openWorkspace(on: machine, config: nil)
        }
        onMachineAction = { [weak window] in window?.forms.runPaletteAction(.machine($0)) }
        onEditMachine = { [weak window] in window?.forms.editMachine($0) }
        view.machineViews.onReconnect = { [weak window] name, ended in
            guard let actions = window?.machineActions?() else { return ended(MachineSetup.ServerGone()) }
            actions.reconnect(name, ended)
        }
        onCloseAgent = { [weak window] in window?.controlCoordinator.requestClose(agent: $0) }
        view.canDockAgent = { [weak window] in window?.controlCoordinator.canDock(float: $0) == true }
        view.onDockAgent = { [weak window] in window?.controlCoordinator.dock(float: $0) }
    }
}
