# Worktrees and commands on a machine

`WorktreeStore` lists, makes and removes a repo's worktrees on any machine. Both the app and `zen` use it. Every call blocks, so the app calls it off the main thread. They live in `~/.zenterm/worktrees` on the machine that owns the repo.

## Running a command

- **`MachineCommand` runs a program on a machine, and every git call goes through it.** For this machine it uses `Subprocess`, the one place that starts a process and reads its output.
- **Every git call has a limit:** 30 seconds to read, 5 minutes to check out files. Past it, the whole process group ends, hooks included.
- **A view that reads git status cancels it when it goes.** `GitRepoStatus.refresh`, `refreshChurn` and `refreshWorktrees` return a token, and nothing warns when you drop it. The read then holds one of a few queue places for up to 30 seconds.
- **Undo a create that timed out under the short limit.** The hook that hung it would hang the undo too.
- **`fileExists` can answer nil.** That means the check didn't run. Never read it as missing.
- **On a Mac, git without Command Line Tools opens a system dialog.** `GitCommand` checks first.
- **A git failure is not "no repository".** Only git's own words for that, or a missing folder, count. Git runs with `LC_ALL=C` so the words match.
- **The home folder is never treated as a repo around another folder,** or dotfiles in `~` would claim everything.

## Making one

- **Git is the only list.** ZenTerm keeps no record of its own.
- **Claim the branch and the folder, don't check for them.** The undo deletes only what was claimed, and leaves a branch that moved.
- **Undo in this order:** the worktree, its folder, `prune`, then the branch.
- **An existing branch is never deleted by an undo.**
- **Check a branch name by hand for a leading dash.** Git's own check accepts `-m`.
- **Use `--no-track`,** or the first push is refused.
- **A workspace inside a repo opens at its own folder in the new worktree.** `GitRepo.mirrored` is nil when that folder isn't on the branch.

## Copying ignored files

The `carry` setting lists ignored files to copy in. People read "copy". The setting keeps its name.

- **It copies only what is listed.** Tracked files, links that leave the workspace and files already there are refused.
- **It runs as `sh` on the worktree's machine,** on this Mac too, so no path touches the disk directly.
- **The remove question lists what was copied.** When it can't tell, it lists everything, so it may overstate what is lost and never hides it.

## Removing one

- **It can't be cancelled, and the branch stays.** A locked worktree is refused.
- **Tabs close when the removal finishes, never when the person confirms.**
- **A worktree removed outside ZenTerm stays open, marked as removed,** because an agent may still be running in it. Only the machine that owns the folder can tell.
