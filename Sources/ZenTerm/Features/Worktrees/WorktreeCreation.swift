import Foundation
import WorktreeKit

enum WorktreeCreation {
    struct Created {
        let workspace: Workspace
        let origin: WorktreeOrigin
        let carry: CarryReport
    }

    static func start(
        _ request: WorktreeStore.Request, from target: RepoPickerOverlay.CreateTarget,
        onPhase: ((String) -> Void)? = nil, completion: @escaping (Result<Created, Error>) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try run(request, from: target, onPhase: onPhase) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    nonisolated private static func run(
        _ request: WorktreeStore.Request, from target: RepoPickerOverlay.CreateTarget,
        onPhase: ((String) -> Void)?
    ) throws -> Created {
        let workspace = target.workspace
        let made = try WorktreeStore.make(
            request, from: workspace, repo: target.repo, on: .thisMac,
            onEntry: onPhase.map { onPhase in
                { name in DispatchQueue.main.async { onPhase("Copying \(name)") } }
            })
        let opened = RepoPickerOverlay.workspace(for: made.worktree, parent: workspace, repoRoot: made.repoRoot)
        return Created(
            workspace: opened, origin: WorktreeOrigin(parent: workspace, worktree: made.worktree), carry: made.carry)
    }
}
