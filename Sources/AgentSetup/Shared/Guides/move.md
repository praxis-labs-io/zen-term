## Move a workspace

```sh
zen workspace move ~/code/app --dir up       # one place up in the sidebar
zen workspace move api --dir down --by 2     # two places, or as far as the end
```

- The workspace is a folder or a title, and your pane's own by default.
- A workspace moves with its worktrees as one block. Naming a worktree moves the
  whole block, and nothing reorders inside it.
- It stays among its machine's workspaces. A move never crosses a window or a
  machine.
- It prints the machine's workspaces in their new order, top first.
- It keeps the user's focus where it is.
- The order survives a restart and reaches the user's other Macs.
- It needs ZenTerm running on this Mac, and exits 3 without it.
- Move only a workspace the user names, or one you opened.

A refusal exits 1 with a code:

| Code | Means |
| --- | --- |
| `refused` | it is already at that end, or its machine is not connected |
| `not_found` | no open workspace has that folder or title |
| `ambiguous` | more than one does, so name it by its folder |

## Move a tab

```sh
zen tab move w1.t3 --dir left                    # one place left in the tab bar
zen tab move w1.t3 --dir right --by 2            # two places, or as far as the end
zen tab move w1.t3 --workspace ~/code/api        # to the end of another workspace's bar
zen tab move w1.t3 --workspace api --focus       # and show it there
```

- The tab is a `w1.t3` address, and your pane's own by default. It keeps that
  address after a move.
- Pass `--dir` or `--workspace`, not both.
- The tab keeps its panes, drawers, Scratch and floats. Every program keeps
  running.
- It stays in its window and on its machine.
- A workspace closes when its last tab leaves it.
- It prints the workspace the tab is in and that workspace's tabs, leftmost
  first.
- It keeps the user's focus where it is unless you pass `--focus`. A tab that
  was showing leaves the user in its old workspace, unless that closed it.
- It needs ZenTerm running on this Mac, and exits 3 without it.
- Move only a tab you opened or one the user names.

A refusal exits 1 with a code:

| Code | Means |
| --- | --- |
| `refused` | it is already there or at that end, or the workspace is in another window or on a machine that differs or is not connected |
| `not_found` | no tab has that address, or no open workspace has that folder or title |
| `ambiguous` | more than one workspace does, so name it by its folder |
