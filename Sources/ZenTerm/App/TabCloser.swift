import TabKit

// Closes the tabs a person asks to close, after one question when any has work running.
@MainActor
final class TabCloser {
    private unowned let owner: WindowController

    init(owner: WindowController) {
        self.owner = owner
    }

    func request(_ id: TabID) {
        guard let workspace = owner.workspace(of: id), !owner.offline.refuses(workspace, .close) else { return }
        let children = owner.controlCoordinator.childStakes(closing: [id])
        ask(children.tabPrompt(closing: id, window: owner), about: id, in: workspace) { [weak owner] in
            owner?.closeTab(id, by: .user)
        }
    }

    func requestOthers(keeping kept: TabID) {
        guard let workspace = owner.workspace(of: kept), !owner.offline.refuses(workspace, .close) else { return }
        let closing = workspace.tabIDs.filter { $0 != kept }
        guard !closing.isEmpty else { return }
        let children = owner.controlCoordinator.childStakes(closing: Set(closing))
        ask(children.otherTabsPrompt(closing: closing, window: owner), about: kept, in: workspace) {
            [weak owner, weak workspace] in
            guard let owner, let workspace else { return }
            owner.closeTabs(closing, of: workspace) { owner.closeTab($0, by: .user) }
        }
    }

    private func ask(
        _ prompt: ConfirmPrompt?, about tab: TabID, in workspace: WorkspaceController, close: @escaping () -> Void
    ) {
        guard let prompt else { return close() }
        owner.forms.presentConfirm(
            prompt, scope: .tab(tab), onConfirm: owner.offline.rechecking(workspace, .close, close))
    }
}
