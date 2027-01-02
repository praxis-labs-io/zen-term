# Files ZenTerm keeps

`~/.zenterm` holds work a person would want after uninstalling the app. It belongs to one user on one machine, and nothing copies it between machines. A preview server, a token and a scroll position don't belong there.

| Data | Where it lives |
| --- | --- |
| Work the person keeps | a feature's own folder in `~/.zenterm`, or a place they chose |
| Settings | the config files |
| Layouts, recovery files, private records | the app's state folder |
| Sockets, caches, indexes | runtime and cache folders |
| Logins and tokens | never in `~/.zenterm` |

Two features write there today: `worktrees` (`WorktreeStore`) and `workspaces` (`WorkspaceStore`).

## Writing a file

- **Ask `zenterm_home` for the path.** With no known home folder it answers nothing, and the caller reports that. Never write somewhere else instead.
- **Write with `write_managed_file`.** It refuses links below `~/.zenterm`, replaces a file whole and keeps its permissions. It blocks on the disk, so call it off the main thread.
- **`NotConfirmed` means the new contents are there but may not survive a power cut.**
- **The last of two writers wins.** A feature with two writers needs its own lock.

## Adding a feature that keeps files

- Say which folder it owns, who writes it, and what deletes its files. Nothing cleans the whole store.
- Look up a path without creating it. Create folders on the first write.
- Use files a person can open. Give your own formats a version, and leave a newer one alone.
- Treat what you read as untrusted. A file being there runs nothing and grants nothing.

## Kept pages

`zen page new <template> <name>` keeps a page in `~/.zenterm/workspaces/<workspace>/pages/<name>`.

- **The main checkout's folder names the workspace,** so every worktree of a repo shares one folder.
- **`workspace.json` records which folder it belongs to.** Another workspace with the same name gets a suffix. A record from a newer version is left alone.
- **A checkout git can't read is refused,** since its own folder would name the wrong workspace.
- **ZenTerm deletes no kept page.** Removing a worktree, a workspace or the repo leaves them.
- **A repo that is renamed starts a new folder.** Its old pages stay in the old one.
