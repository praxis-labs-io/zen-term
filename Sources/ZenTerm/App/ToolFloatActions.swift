import AppKit

// Runs what a tool float's menus offer on the float they were opened from, whichever float is on screen.
@MainActor
struct ToolFloatActions {
    unowned let owner: WindowController

    func menu(of float: ToolFloat) -> [[RowMenu.Item]] {
        let running = owner.floats.surfaceID(float.id)
        return ToolFloatMenu.groups(of: float, isRunning: running != nil) { [weak owner] action in
            guard let owner else { return }
            switch action {
            case .edit: ToolFloatActions(owner: owner).edit(float.id)
            case .hideFromToolbar: ToolFloatActions(owner: owner).hideFromToolbar(float)
            case .close: running.map { owner.controlCoordinator.requestClose(agent: $0, refusing: .closeFloat) }
            }
        }
    }

    // By id, since a float on screen keeps the settings it opened with. A card takes a shown float's place.
    func edit(_ id: String) {
        guard let float = ToolFloatCatalog.userDefined.first(where: { $0.id == id }) else { return }
        owner.floats.removePresentation()
        owner.forms.runPaletteAction(.editToolFloat(float))
    }

    private func hideFromToolbar(_ float: ToolFloat) {
        ToolFloatConfigWriter.hideFromToolbar(id: float.id) { [weak owner] failure in
            guard let owner, !owner.didTearDown else { return }
            if let failure { return owner.showToast(ToolFloat.hideFailedToast(reason: failure)) }
            guard owner.floats.surfaceID(float.id) != nil else { return }
            owner.showToast(float.hiddenWhileRunningToast)
        }
    }
}
