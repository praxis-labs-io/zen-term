extension SidebarController {
    func bindMachineActions(to window: WindowController) {
        onFoldsChanged = { [weak window] in window?.workspacesCoordinator.foldsChanged() }
        onAddOnMachine = { [weak window] in window?.workspacesCoordinator.openWorkspace(on: $0, config: nil) }
        onMachineAction = { [weak window] in window?.forms.runPaletteAction(.machine($0)) }
        view.machineViews.onReconnect = { [weak window] name, ended in
            guard let actions = window?.machineActions?() else { return ended(MachineSetup.ServerGone()) }
            actions.reconnect(name, ended)
        }
    }
}
