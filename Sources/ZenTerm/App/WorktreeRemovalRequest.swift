import Foundation
import WorktreeKit

// Reads what a worktree holds, asks, then removes it. The picker and the sidebar each show the confirm their own way.
@MainActor
struct WorktreeRemovalRequest {
    typealias Present = @MainActor (_ prompt: ConfirmPrompt, _ remove: @escaping () -> Void) -> Void

    unowned let owner: WindowController

    // An open worktree's workspace keeps its folder and name, so git says what else it is.
    func ask(toRemove origin: WorktreeOrigin, present: @escaping Present) {
        let repo = origin.parent.path
        let folder = FolderSpelling.resolvedFolder(origin.path)
        DispatchQueue.global(qos: .userInitiated).async { [weak owner] in
            let listed = Result { try WorktreeStore.list(in: repo, on: .thisMac, pruning: false) }
            let found = listed.map { worktrees in
                worktrees.first { FolderSpelling.resolvedFolder($0.path) == folder }
            }
            DispatchQueue.main.async {
                guard let owner else { return }
                switch found {
                case .success(let worktree?):
                    WorktreeRemovalRequest(owner: owner).ask(
                        toRemove: worktree, from: origin.parent, present: present)
                case .success(nil): owner.showToast(WorktreeToasts.removeUnlisted(name: origin.name))
                case .failure(let error):
                    owner.showToast(
                        WorktreeToasts.removeFailed(name: origin.name, reason: error.localizedDescription))
                }
            }
        }
    }

    func ask(toRemove worktree: Worktree, from parent: Workspace, present: @escaping Present) {
        let closes = owner.onClosedByRemovalAtPath?(worktree.path) ?? owner.closedByRemoval(atPath: worktree.path)
        let carry = parent.carry
        DispatchQueue.global(qos: .userInitiated).async { [weak owner] in
            let carried = WorktreeCarry.carried(carry, in: worktree.path, on: .thisMac)
            let state = WorktreeStore.state(worktree, on: .thisMac)
            DispatchQueue.main.async {
                guard let owner, !owner.worktreeRemovals.isRemoving(worktree.path) else { return }
                let prompt = WorktreeRemovalMessage.prompt(
                    for: worktree, state: state, carried: carried, closes: closes)
                present(prompt) { [weak owner] in
                    owner.map { WorktreeRemovalRequest(owner: $0).remove(worktree, from: parent) }
                }
            }
        }
    }

    private func remove(_ worktree: Worktree, from parent: Workspace) {
        owner.worktreeRemovals.remove(worktree, in: parent.path) { [weak owner] error in
            guard let owner, let error else { return }
            owner.showToast(WorktreeToasts.removeFailed(name: worktree.name, reason: error.localizedDescription))
        }
    }
}
