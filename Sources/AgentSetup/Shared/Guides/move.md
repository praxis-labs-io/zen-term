## Move a pane in its tab

```sh
zen pane move tests --dir left               # one step left, right, up or down
zen pane arrange tests --flip vertical       # reverse its column, top to bottom
zen pane arrange tests --flip horizontal     # reverse its row, left to right
zen pane arrange tests --rotate              # turn its row into a column, or back
zen pane arrange tests --equalize            # even out its row or column
zen pane arrange tests --equalize-all        # even out every one in the tab
```

- A tab's layout is rows and columns, one inside another. Here A, B and a column
  make a row, and the column holds C over D:

  ```text
  +---+---+---+
  |   |   | C |
  | A | B +---+
  |   |   | D |
  +---+---+---+
  ```

- A move exchanges places with the pane beside it: A right gives B, A. Beside a
  row or column it joins it: B right goes in with C and D. At the end of its own
  row or column it leaves it: C left sits between B and D, at full height.
- Rotate is one way: a rotated row or column joins the one around it, so a second
  `--rotate` turns the larger one.
- A pane takes the size its new place gives it.
- Each prints the tab's new layout: its canvas `size`, and every tiled pane's
  `bounds`.
- The user's focus stays where it is. Pass `--focus` only when the user asked to
  see the result.
- A drawer, Scratch and a float are not in the layout, so none moves this way.
- They need ZenTerm running on this Mac, and exit 3 without it.
- Move only a pane you started, or one the user names.

A refusal exits 1 with a code:

| Code | Means |
| --- | --- |
| `refused` | it is already at that edge, it has no row or column to change, its tab is in Focus Mode, or its machine is not connected |
| `failed` | the panes don't fit that way: each needs 320 by 240 points |
| `bad_request` | it is in a drawer or Scratch, or it is a float |
| `not_found` | no pane has that address, name or token |
| `ambiguous` | more than one pane has that name |

## Move a pane to another tab

```sh
zen pane move tests --tab w1.t3              # to the end of that tab's layout
zen pane move tests --new-tab                # to a new tab in its own workspace
zen pane move tests --new-tab --workspace api   # to a new tab in another workspace
```

- The pane keeps what it is running, its scrollback or its page, and its token
  and address. Nothing restarts.
- It joins the end of the tab's outer row or column, and takes the size that gives it.
- An agent's float panes go with its pane. A page it floated stays in the tab
  it left, and ends if that tab closes.
- The tab it leaves closes when that was its last tiled pane, and the workspace
  closes when that was its last tab. A drawer or Scratch still running there
  ends with the tab, so that move is `refused` until you pass `--force`. Pass
  it only when the user asked for what it ends.
- It stays in its window and on its machine. Name another workspace by its
  folder or title.
- It prints the layout of the tab the pane is now in.
- The user's focus stays where it is. Pass `--focus` only when the user asked to
  see the pane.
- A tab in Focus Mode takes no pane, and a pane leaving a tab ends Focus Mode there.
- A drawer's or Scratch's pane moves too. `--tab` with its own tab puts it back in
  that tab's layout. An agent's float does not move.

A refusal exits 1 with a code:

| Code | Means |
| --- | --- |
| `refused` | it is a tiled pane already in that tab, it is the only pane in its tab and the new tab is in the same workspace, the target is in another window, on another machine or in Focus Mode, its machine is not connected, or the tab it empties has a program running |
| `failed` | the tab has no room: each pane needs 320 by 240 points |
| `bad_request` | it is a float, or the command names more than one of `--dir`, `--tab` and `--new-tab` |
| `not_found` | no pane, tab or workspace has that address, name or token |
| `ambiguous` | more than one pane has that name |

## Move a pane into a drawer

```sh
zen pane move tests --drawer bottom              # its own tab's bottom drawer
zen pane move tests --tab w1.t3 --drawer right   # another tab's right drawer
zen pane move tests --tab w1.t1                  # out again, to the end of a tab's layout
```

- A hidden drawer shows when a pane moves in.
- A drawer holds one pane. A pane already there takes the exact place the moved
  pane left, so the two swap and nothing ends.
- A tab's only tiled pane can go into its own empty drawer. A new shell, the one
  that drawer starts when first shown, takes the pane's place in the layout.
- It prints the tiled panes of the tab, so a pane in a drawer is not listed.
  `zen list` shows it.
- The rules for a move to another tab apply. An empty drawer takes the last
  tiled pane of another tab, and that tab closes. A swap closes nothing.

A refusal exits 1 with a code:

| Code | Means |
| --- | --- |
| `refused` | it is already in that drawer, or a move to another tab would be refused |
| `bad_request` | it is a float, or the command names `--dir` or `--new-tab` too |
| `not_found` | no pane or tab has that address, name or token |

## Move a pane into Scratch

```sh
zen pane move tests --scratch                # its own tab's Scratch
zen pane move tests --tab w1.t3 --scratch    # another tab's Scratch
zen pane move notes --tab w1.t1              # out again, to the end of a tab's layout
zen pane move notes --drawer bottom          # out again, into a drawer
```

- Scratch is the one float a tab has of its own. A pane, a page included, keeps
  running in it while it is hidden.
- Scratch stays hidden when a pane moves in, unless you pass `--focus`.
- Scratch holds one pane. A pane already there takes the exact place the moved
  pane left, so the two swap and nothing ends.
- A tab's only tiled pane can go into its own empty Scratch. A new shell takes
  the pane's place in the layout.
- It prints the tiled panes of the tab, so a pane in Scratch is not listed.
  `zen list` shows it as a float.
- The rules for a move to another tab apply, but Focus Mode in the target tab
  does not stop it. An empty Scratch takes the last tiled pane of another tab,
  and that tab closes. A swap closes nothing.

A refusal exits 1 with a code:

| Code | Means |
| --- | --- |
| `refused` | it is already in that Scratch, or a move to another tab would be refused |
| `bad_request` | it is an agent's float, or the command names `--dir`, `--new-tab` or `--drawer` too |
| `not_found` | no pane or tab has that address, name or token |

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
| `failed` | its terminal has not started, or its server did not answer |
| `not_found` | no pane has that name, address or token, or it closed first |
| `ambiguous` | more than one pane has that name |
