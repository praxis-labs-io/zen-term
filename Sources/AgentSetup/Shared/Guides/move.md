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
