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

## Dock a float

```sh
zen pane dock review            # the float named review becomes a pane in its tab
zen pane dock review --focus    # and shows it
```

- Dock turns an agent float into a tiled pane. It joins the end of its tab's
  layout: the right of a row, the bottom of a column.
- Dock changes how long the pane lives. A float closes when the agent that
  started it exits, or when that agent's pane closes. A docked pane keeps
  running after both, until its program exits or someone closes it.
- It stays its parent's child. Its reports and notes still reach a parent that
  is running.
- It is one way. Nothing turns a pane into a float.
- Its program keeps running through the dock, and it keeps its address, name
  and token.
- Without a pane it docks your own, when you run in a float.
- It prints the pane's token, address and new bounds.
- It keeps the user's focus where it is unless you pass `--focus`.
- It needs ZenTerm running on this Mac, and exits 3 without it.
- Dock only a float you started, or one the user names.
- After a timeout, run `zen list --pretty` before you dock again: the dock may
  have landed.

A refusal exits 1 with a code:

| Code | Means |
| --- | --- |
| `bad_request` | the pane is not an agent float: it is tiled, a drawer, Scratch or a page |
| `refused` | the float runs on another machine than its workspace, its tab is in Focus Mode or has no room for another pane, or its ZenTerm Server is older than the app and needs an update |
| `failed` | a terminal in the tab has not started, or the server did not answer |
| `not_found` | no pane has that name, address or token, or it closed first |
| `ambiguous` | more than one pane has that name |
