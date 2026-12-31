import AppKit

final class WorkspacesScreen: OnboardingStep {
    let idea = StepIdea(
        icon: "folder", title: "Give each project a workspace",
        text: "A workspace is a folder with its own tabs and panes. They keep running while you work in another.",
        shortcut: .switchWorkspace)
    private let setup: OnboardingWorkspaceSetup
    private weak var view: OnboardingFoldersView?

    init(setup: OnboardingWorkspaceSetup) {
        self.setup = setup
    }

    func mount(_ context: OnboardingStepContext) -> OnboardingStepPiece {
        let view = OnboardingFoldersView(
            choose: { [weak self] in self?.choose(in: $0, during: context.lifetime) },
            remove: { [weak setup] in setup?.remove($0) })
        self.view = view
        context.lifetime.onCancel { [weak self] in self?.view = nil }
        refresh()
        return OnboardingStepPiece(view: view, focusStops: { [weak view] in view?.focusStops ?? [] })
    }

    func refresh() { view?.render(setup.list, isFinishing: setup.isFinishing) }

    private func choose(in host: NSWindow?, during visit: ShowcaseLifetime) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let start = setup.folders.last ?? home
        FolderPanel.choose(in: host, from: start, multiple: true) { [weak self, weak visit] folders in
            guard let visit, !visit.isCancelled else { return }
            self?.setup.add(folders)
        }
    }
}
