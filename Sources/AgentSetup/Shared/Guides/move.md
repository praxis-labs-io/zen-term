## Pick the verb

| You want to | Run |
| --- | --- |
| step a pane left, right, up or down | `zen pane move tests --dir left` |
| put a pane beside another | `zen pane move tests --right-of api`, or `--left-of`, `--above`, `--below` |
| put a pane between two neighbors | `zen pane move tests --between api logs` |
| trade two panes' places | `zen pane move tests --swap api` |
| give a pane a whole edge of the tab | `zen pane move tests --edge down` |
| flip or even out a row or column | `zen pane arrange tests --flip horizontal` |
| send a pane to another tab | `zen pane move tests --tab w1.t3` |
| send a pane to a new tab | `zen pane move tests --new-tab` |
| put a pane in a drawer or Scratch | `zen pane move tests --drawer bottom` |
| turn a pane back into its agent's float | `zen pane move review --float` |
| reorder a tab, or send it to a workspace | `zen tab move w1.t3 --dir left` |
| reorder a workspace in the sidebar | `zen workspace move api --dir up` |
| turn an agent float into a pane | `zen pane dock review` |

`zen list --pretty` gives each pane's address and name, each tab's `w1.t3`
address and where each pane sits. A pane is its address, name or token.

## Rules for every move

- Move only a pane you started, or one the user names. The same goes for a tab
  and a workspace.
- The user's focus stays where it is. Pass `--focus` only when the user asked to
  see the result.
- A moved pane keeps its program and scrollback, or its page and session, and its
  token and address. Nothing restarts, and a waiting agent is still waiting.
- It takes the size its new place gives it. Each tiled pane needs 320 by 240
  points.
- A move stays in its window and on its machine.
- There is no undo. Move it back.
- A move made on another Mac that has this layout open shows here live.
- These verbs need ZenTerm running on this Mac, and exit 3 without it.

## Place a pane in a tab

A tab's layout is rows and columns, one inside another. Here A, B and a column
make a row, and the column holds C over D:

```text
+---+---+---+
|   |   | C |
| A | B +---+
|   |   | D |
+---+---+---+
```

A row or column left with one pane goes away, and that pane takes its place:
move D out and C stands at full height beside B.

`--dir` steps a pane one place:

```sh
zen pane move tests --dir left
```

- Beside a pane, the two exchange: A moved right gives B, A.
- Beside a row or column, it joins it: B moved right goes in with C and D.
- At the end of its own row or column, it leaves it: C moved left sits between B
  and D, at full height.
- At the edge of the tab, the move is refused.

The others name the place:

```sh
zen pane move tests --right-of api               # the right half of api
zen pane move tests --between api logs           # on the divider between them
zen pane move tests --swap api                   # tests and api trade places
zen pane move tests --edge down                  # the whole bottom edge
zen pane move tests --tab w1.t3 --edge left
```

- `--between` takes two neighbors of one row or column, and gives the pane an
  even share of it. Above, A and B are neighbors and A and C are not. B is a
  neighbor of both C and D, since the column is one member of the row.
- `--left-of`, `--right-of`, `--above` and `--below` take the pane to split, and
  one move takes one of them.
- Those four and `--between` use the tab their panes are in, so a pane can come
  from another tab. `--edge` uses the pane's own tab, or the `--tab` one.
- `--swap` takes two tiled panes of one tab. Every row and column keeps its
  size.

`zen pane arrange <pane>` changes the pane's row or column, not its place:

```sh
zen pane arrange tests --flip vertical       # reverse its column, top to bottom
zen pane arrange tests --flip horizontal     # reverse its row, left to right
zen pane arrange tests --equalize            # even out its row or column
zen pane arrange tests --equalize-all        # even out every one in the tab
```

`move` and `arrange` print the tab's canvas `size` and every tiled pane's
`bounds`:

```json
{
  "panes" : [
    { "address" : "t4", "bounds" : { "height" : 422, "width" : 672, "x" : 0, "y" : 0 }, "pane" : 41 },
    { "address" : "t7", "bounds" : { "height" : 422, "width" : 672, "x" : 0, "y" : 430 }, "pane" : 44 },
    { "address" : "t5", "bounds" : { "height" : 852, "width" : 332, "x" : 680, "y" : 0 }, "pane" : 42 },
    { "address" : "t6", "bounds" : { "height" : 852, "width" : 332, "x" : 1020, "y" : 0 }, "pane" : 43 }
  ],
  "size" : { "height" : 852, "width" : 1352 },
  "tab" : "w1.t2"
}
```

### Worked example

Start from the layout above, with panes named `a`, `b`, `c` and `d`. The goal is
A over D on the left, B to their right, and C across the bottom.

```sh
zen pane move d --below a                    # A over D, then B, then C
zen pane move c --edge down                  # C across the bottom
```

```text
+---+---+
| A |   |
+---+ B |
| D |   |
+---+---+
|   C   |
+-------+
```

## Send a pane to another tab

```sh
zen pane move tests --tab w1.t3                     # to the end of that tab's layout
zen pane move tests --new-tab                       # to a new tab in its own workspace
zen pane move tests --new-tab --workspace api       # to a new tab in another workspace
```

- It prints the layout of the tab the pane is now in.
- An agent's float panes go with its pane. A page it floated stays in the tab it
  left, and ends if that tab closes.
- A tab closes when its last tiled pane leaves, and a workspace when its last tab
  does. A move never stops a program: when a drawer, Scratch or float there is
  running one, the tab stays and a new shell takes the pane's place.
- A tab's only pane is refused a new tab in the same workspace when closing the
  tab would stop nothing.
- Leaving a tab ends Focus Mode there. A tab in Focus Mode takes no pane from
  another tab, and a move to a place in its layout is refused.

## Drawers and Scratch

```sh
zen pane move tests --drawer bottom              # its own tab's bottom drawer
zen pane move tests --tab w1.t3 --drawer right   # another tab's right drawer
zen pane move tests --scratch                    # its own tab's Scratch
zen pane move tests --tab w1.t3 --scratch        # another tab's Scratch
zen pane move tests --tab w1.t1                  # out, to the end of that tab's layout
zen pane move tests --left-of api                # out, beside a tiled pane
```

- A drawer and Scratch each hold one pane. A pane already there takes the exact
  place the moved pane left, so the two swap and nothing ends.
- A hidden drawer shows when a pane moves in. Scratch stays hidden unless you
  pass `--focus`, and its program keeps running.
- A tab's only tiled pane can go into its own empty drawer or Scratch. What
  that drawer or Scratch starts when first shown, a configured command or a
  shell, takes the pane's place.
- `--dir` and `arrange` act on tiled panes only. Bring a pane out with `--tab`
  and its own tab, or a place: `--left-of`, `--between`, `--edge` and the like.
- The output lists tiled panes only. `zen list` shows the rest.

## Back to an agent's float

```sh
zen pane move review --float            # a float of the agent that started it
zen pane move review --float --focus    # and shows it
```

- It works on a docked pane, and on one an agent started with `zen pane run
  --tab`, while that agent still runs in its pane.
- The float opens over the tab that holds the agent's pane, and stays hidden
  unless you pass `--focus`.
- The pane keeps its program, scrollback, address and name. It closes when that
  agent exits or its pane closes, as before a dock.
- A tab the pane empties closes. When the agent's pane is in that same tab, the
  tab stays.

## Tabs and workspaces

```sh
zen tab move w1.t3 --dir left                    # one place left in the tab bar
zen tab move w1.t3 --dir right --by 2            # two places, or as far as the end
zen tab move w1.t3 --workspace ~/code/api        # to the end of another workspace's bar
zen workspace move ~/code/app --dir up           # one place up in the sidebar
zen workspace move api --dir down --by 2         # two places, or as far as the end
```

- A tab keeps its address, panes, drawers, Scratch and floats. Its old workspace
  closes when it was the last tab there. It is your pane's own tab by default.
- `tab move` prints the workspace the tab is in and its tabs, leftmost first:

  ```json
  {
    "folder" : "/Users/me/code/api",
    "tabs" : [ { "id" : "w1.t3", "title" : "shell" }, { "id" : "w1.t2", "title" : "api" } ],
    "window" : "w1",
    "workspace" : "api"
  }
  ```

- A workspace is a folder or a title, and your pane's own by default. It moves
  with its worktrees as one block, and stays among its machine's workspaces. A
  worktree moves among its workspace's worktrees, and never leaves them. No verb
  moves the worktrees of a closed workspace as a block. The user drags its row in
  the sidebar.
- `workspace move` prints that machine's workspaces, top first:

  ```json
  {
    "window" : "w1",
    "workspaces" : [ { "folder" : "/Users/me/code/api", "title" : "api" }, { "folder" : "/Users/me", "title" : "me" } ]
  }
  ```

## Dock a float

```sh
zen pane dock review            # the float named review becomes a pane in its tab
zen pane dock review --focus    # and shows it
```

- It joins the end of its tab's layout: the right of a row, the bottom of a
  column. It keeps its program, address, name and token.
- A float closes when the agent that started it exits, or when that agent's pane
  closes. A docked pane runs until its program exits or someone closes it.
- It stays its parent's child, so its reports still reach a running parent.
- `zen pane move review --float` turns it back while its parent agent runs.
- Without a pane it docks your own, when you run in a float.
- Dock only a float you started, or one the user names.
- After a timeout, run `zen list --pretty` before you dock again.
- It prints the pane's token, address and bounds:

  ```json
  { "address" : "t9", "bounds" : { "height" : 852, "width" : 332, "x" : 1020, "y" : 0 }, "pane" : 61 }
  ```

## Refusals

A refusal exits 1, prints a message and a code, and changes nothing. A wrong
combination of flags exits 2. A pane move's message can start with
`Pane 41 did not move.`

| The message says | Code | Do |
| --- | --- | --- |
| `already at the left edge of its tab`, or right, top, bottom | `refused` | stop, or use `--edge` |
| `is not in a column`, `is not in a row`, `is the only pane in its tab's layout` | `refused` | nothing to flip or equalize |
| `already in that place`, `that tab`, `that drawer` or `in Scratch` | `refused` | nothing, it is there |
| `are not neighbors in a row or column` | `refused` | name two neighbors, or use `--right-of` or the like |
| `is in Focus Mode. Exit Focus Mode` | `refused` | ask the user to exit Focus Mode in that tab |
| `only one in its tab, so a new tab would hold what this one does` | `refused` | leave it, since closing its tab would stop nothing |
| `two panes swap only inside one` | `refused` | move one into the other's tab first |
| `cannot move to another window` | `refused` | pick a place in the pane's or tab's window |
| `cannot move to another machine` | `refused` | pick a place on the same machine |
| `is not connected, so its workspaces can't change` | `refused` | tell the user |
| `That tab is already first in` or `last in` | `refused` | stop, it is at that end |
| `That tab is already in` | `refused` | nothing, it is there |
| `is already first on` or `last on` | `refused` | stop, the workspace is at that end |
| `The float runs on` | `refused` | leave it a float |
| `The tab has no room`, `The tab is in Focus Mode`, from `dock` | `refused` | tell the user |
| `is older than this app. Update it` | `refused` | ask the user to update ZenTerm Server |
| `The panes don't fit that way`, `That tab has no room for another pane` | `failed` | pick a larger pane, another edge or another tab |
| `has no float to move to` | `refused` | leave it a pane: no agent started it, or that agent is gone |
| `cannot move to another window` | `refused` | leave it a pane |
| `did not let the pane end with its parent` | `failed` | tell the user what it says |
| `A page cannot move to a float` | `bad_request` | move only a terminal pane there |
| `has not started` | `failed` | wait, then try again |
| `did not let the float outlive its parent` | `failed` | tell the user what it says |
| `docked, and its tab has not drawn it` | `failed` | check `zen list --pretty`; the dock landed |
| `A float stays with the pane that started it` | `bad_request` | move its parent, or dock it first |
| `is a drawer, which` or `is a float, which` | `bad_request` | bring it into the layout first, or dock it |
| `is not in a tab's layout, so nothing can be placed against it` | `bad_request` | name a tiled pane |
| `is not an agent float` | `bad_request` | dock only a float |
| `is not a tab address like w1.t3` | `bad_request` | copy the address from `zen list` |
| `There is no pane`, `There is no tab`, `No workspace is open at` | `not_found` | run `zen list --pretty` |
| `closed first`, `closed as it moved`, `closed before it docked`, `is gone` | `not_found` | run `zen list --pretty` |
| `No ZenTerm window is open`, `No tab is open`, `No pane is open` | `not_found` | tell the user |
| `panes are named`, `open workspaces`, `is the name of pane` | `ambiguous` | use the address or token, or the folder |

The Move Pane To and Move Tab To pickers, the header buttons and the mouse drag
are the user's. Each place they reach has a command above, so look for no other.
