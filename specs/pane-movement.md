# Pane movement

A person can rearrange what is open without closing and reopening it. A pane, a tab or a workspace is picked up
and dropped in a slot, by keyboard, by mouse, or by `zen`.

`PaneKit` holds the tree operations: `PaneTree.placing`, `moving`, `flippingRun`, `equalizingRun` and
`equalizingAllRuns`. A `PaneRearrangement` runs each of them but `placing` on a live tab, from its command,
`pane.move` or `pane.arrange`. A pane drags by its header, a tab by its chip and a workspace by its nav row.

## The model

**Three things move:** a pane, a tab, a workspace. A branch of panes never moves as a unit. There is no
multi-selection. A tab never joins another tab. Its panes move one at a time.

**A move never crosses a window or a machine.** A workspace lives on one machine, so a move inside a workspace is
always allowed. A pane or tab aimed at a workspace on another machine is refused.

| Thing | Destinations |
| --- | --- |
| Pane | a slot in its own tab, another tab, a new tab, another workspace, the bottom or right drawer, Scratch, its parent agent's float |
| Tab | a place in the tab bar, another workspace |
| Workspace | a place in its machine's section of the nav |
| Agent float | the tab's tiled layout. See Dock. |

A page pane moves under every rule a terminal pane does.

## Rules for every move

- **Focus follows the moved thing** when a person moves it. A move by `zen` keeps focus where it is unless
  `--focus` is passed.
- **The pane takes the size its target gives it.** It keeps nothing of its old size.
- **An emptied container closes as it does today.** The last pane leaving a tab closes the tab. The last tab leaving
  a workspace closes the workspace. No workspace is ever empty.
- **An agent's floats follow its pane** to the pane's new tab, since the tab owns them.
- **A tab keeps its drawers, its Scratch and its floats** when it moves to another workspace.
- **A tab leaves its workspace as a closed tab does, and arrives as an ordinary tab with no recipe.** A configured
  source stays without it after a relaunch. The target restores it with no recipe, so it takes the target's
  environment as any tab there does. Programs that are running keep running.
- **A move that would push a pane under `PaneFloor` is refused** with a toast that names the floor. On an axis
  where the layout is already short of room, as beside a wide drawer, a move is refused only when it needs more.
- **Focus Mode.** A directional move, a flip and an equalize are refused with a toast while a pane is
  zoomed, as split and resize are today. A move to another container exits Focus Mode first, and the pane arrives
  unzoomed.
- **A tab's recipe main pane stays the same pane** through a move inside the tab. A main pane that leaves its tab
  leaves the tab with no main pane and arrives as an ordinary pane, so a restart reruns the recipe's command in
  neither tab.
- **A move never stops a program.** A tab whose last tiled pane leaves closes, unless closing it would stop
  something: a program in a drawer or Scratch, or a running float. Then the tab stays, and a new shell takes the
  pane's place, the one an empty Scratch starts. No confirm shows. One `closeStakes` call decides, and it leaves
  out the moved pane and its floats. A new tab in the same workspace is refused for a tab's only pane only when closing the tab would stop
  nothing, since the new tab would hold what the old one did.
- **Known gap:** a page an agent floated does not follow its pane. It stays in the tab the pane left and ends if
  that tab closes.
- **A pane moves alive.** The surface, its token, its address and its record are handed to the target tab. Nothing
  detaches or reattaches, and a waiting agent is still waiting where it lands.
- **A move to another tab refuses** a target in another window or on another machine, the pane's own tab, a target
  tab in Focus Mode, a target with no room at `PaneFloor`, a float as the source, and a new tab in the
  same workspace for a tab's only pane when closing that tab would stop nothing. A move to a drawer has the same refusals but room, since a drawer has no floor.
- **No undo.** Another move reverses a move.

## A second Mac

**A second Mac applies a move as a move.** A move behaves as defined on the Mac that made it, and a Mac that has
the same layout open ends in the same place with its live state kept: pane tokens, Scratch, drawers, floats, an
agent's waiting state and a page's loaded document.

- A Mac receives the whole layout, not the move.
- **An incoming layout relocates before it compares.** A tab or pane this Mac has open, which the layout lists in
  another container, is handed over live first, by the handover a local move uses. The comparison then creates only
  what is new and removes only what is gone. A float its own tab's tree now lists is one of these.
- **A thing its own container still lists stays**, so one a merge left in two places does not move.
- **An incoming move is never refused.** It ignores `PaneFloor` and Focus Mode in the tab it enters, and Focus Mode
  in the tab it leaves ends only when the zoomed pane is the one that left.
- **Across two windows on the receiving Mac** the window losing the thing lets go first, then the other rebuilds it
  under the same tokens and adopts its Scratch. The tab redraws, a page loads again, a waiting agent reads idle until
  its next event, and a page an agent floated is lost. No window closes before the other holds what it lost.
- **A drawer a pane moves into shows** on the receiving Mac too, so a pane that was on screen does not vanish.
- **Scratch a pane moves into stays hidden** on the receiving Mac, unless Scratch was showing there.
- **Rebuilt, not moved:** a pane whose terminal address has not landed, and a page whose token the layout lists twice.
- Two Macs changing one thing at once is a merge, and the stored arrangement wins.

## The tiled layout

`PaneNode` stays a binary tree, in memory, in `LayoutDocument` and in the merge. The operations below work on a
**run**: a chain of nested splits on one axis, read as one flat list of members with weights. A member is a pane or
a branch on the other axis. An operation flattens the run, changes the list, and rebuilds the nested splits with new
`SplitID`s. Only the runs an operation changes are rebuilt.

**A weight is a member's share of its run with no gap between panes.** A three-way row and its nested binary form
draw the same frames at gap 0. A split draws its first side at `ratio * extent - gap / 2`, so at a real gap no ratio
reproduces a frame once the nesting changes shape. A rebuilt chain nests to the right. A chain that already did draws
the same frames at any gap. Any other chain of n members shifts its dividers by less than (n - 1) * gap / 2.

**Equalize gives equal weights, not equal frames.** At a real gap the first member of an equalized run draws wider
than the last: by gap / 4 for three members and 5 * gap / 12 for four. At the default gap of 8 that is 2 points and
3.3 points. In both, no member is more than gap / 4 off an even share.

This spec says **row** for members side by side and **column** for members stacked. `SplitAxis.vertical` is a row
and `.horizontal` is a column, which reads backwards.

The worked example is a row of A, B and a column. The column holds C over D.

```
+-------+-------+-------+
|       |       |   C   |
|   A   |   B   +-------+
|       |       |   D   |
+-------+-------+-------+
```

### Inserting and removing

- **Insert into a run of n members:** the new member takes 1/(n+1) of the run. The others keep their proportions.
- **Split one pane:** the new pane takes half of it, as `splitting` does today.
- **Remove:** the layout closes up as `closing` does today. `closing` is the removal: `PaneKit` ends no content.
- **Move inside a tab:** the pane is removed first, then inserted, so n counts the members left behind.

### Directional move

Move Pane Left, Right, Up and Down act on the focused tiled pane. For a direction on a given axis:

1. **The pane has a neighbor on that side in its own run.** A neighbor that is a pane exchanges places with it. Each
   place keeps its weight. A neighbor that is a branch takes the pane in, beside the branch's nearest pane, as
   `nearestLeaf` finds it. The pane joins that pane's own run. In a run on the move's axis it lands on the side it
   came from. In a run on the other axis it lands on the side of the nearest pane that its own center is on.
2. **Else the pane leaves its run.** It joins the nearest enclosing run on that axis, beside the branch it left, on
   the side it moved toward.
3. **Else no enclosing run exists on that axis.** The pane becomes a full-height or full-width member at that edge
   of the tab.
4. **Else it is already that edge.** Nothing happens. A directional move never enters a drawer.

In the example: A moved right exchanges with B. B moved right enters the column beside the nearer of C and D. C moved
left leaves the column and sits between B and the column, at full height. C moved down exchanges with D.

### Layout commands

| Command | Acts on | In the example, from C |
| --- | --- | --- |
| Flip Vertical | the nearest column above the focused pane | C and D exchange |
| Flip Horizontal | the nearest row above the focused pane | the order becomes column, B, A |
| Equalize Panes | the focused pane's own run | C and D get equal height |
| Equalize All Panes | every run in the tab | every run evens out |

A flip reverses the members, and each member keeps its weight, so the result is a mirror. A flip with no matching run
does nothing. No command turns a row into a column: a drag to a pane's edge does that, with a preview. An outer run on the same axis as an inner one is reached by focusing a pane that sits in
the outer run.

## Single-pane containers

A drawer and Scratch each hold one pane. `Drawer` holds one `PaneContent` by type. Scratch is a `ToolFloat` with tab
scope, one per tab, outside the pane tree.

- **A drop on an empty one moves the pane in.**
- **A drop on an occupied one swaps.** The pane that was there takes the exact slot the moved pane left, so the
  source layout does not reflow. This holds when the source is another tab, another drawer, or Scratch.
- **A hidden drawer is revealed** by a drop on its edge, then the rule above applies.
- **A pane leaving one** lands in the tab's layout at the slot the move names. `zen pane move --tab` with a drawer
  pane's own tab puts it at the end of the root run.
- **A tab's only tiled pane swaps with a new shell** when it goes to that tab's own empty drawer or Scratch. The
  shell is what that place starts when first shown, a drawer's configured command included, and it takes the pane's
  place in the layout. An offline
  machine refuses the move, since no shell can start there.
- **Move Pane to Tab Layout takes a pane back.** It moves the focused drawer pane, or Scratch's pane while Scratch
  shows, to the end of the tab's layout. A tiled pane is refused. The picker's Tab Layout row and `zen pane move
  --tab` with the pane's own tab make the same move.
- **A drawer's or Scratch's own command refuses its own pane** as already there. The command palette closes a float to
  open, so from the palette a command acts on the layout's focused pane.
- **Scratch's header has a button** before Hide Scratch, in `pip.exit`, that runs Move Pane to Tab Layout. A
  page in Scratch has it too.
- **A person's move shows Scratch.** A move by `zen` leaves it hidden without `--focus`.
- **Focus Mode in the target tab does not refuse a move into Scratch**, which is outside the layout.
- **A swap is never refused for room.** The displaced pane takes a place that already exists.
- **The displaced pane's floats go with it** when the swap is between two tabs.

Drawer edges are bottom and right. There is no left drawer.

`ToolFloatController` starts Scratch's own shell, and releases and receives a live pane. The layout document stores
what Scratch holds. Its terminal carries `zen.tool`, set as it enters and cleared as it leaves. An older app ignores
the stored Scratch and drops it on its next write. The label still restores a terminal this Mac's app started. A
document with a page in Scratch has a newer schema, so an older app neither reads nor writes that machine's layout
until the page leaves Scratch.

## Dock

Dock turns an agent float into a tiled pane that outlives its parent.

- The pane joins the end of the root run of its tab.
- It keeps `zen.parent`, so its reports still reach its parent, and gains `zen.outlive-parent`. That is what
  `zen pane run --tab --outlive-parent` produces, in the parent's tab.
- A docked pane is an ordinary pane and moves as one. Move Pane to Float turns it back.
- A float running on another machine is refused: a tab's tiled panes all run on the workspace's machine.

- Dock Float acts only on the float that is showing. The command palette closes a float to open, so the palette
  does not list it. The float's header leads with a Dock button, which is the main path, and
  the command takes a shortcut in Settings. The button shows on an agent float only: not on Scratch or a tool
  float, and not on a float known to run on another machine than its workspace.
- Dock hands the float's live surface to the tree: `PaneFloats.release(token:)` gives a `PaneInTransit` and
  `PaneCanvasController.receive(_:)` places it at `PaneSlot.rootEnd`. The token and the `SurfaceID` stay, so its
  attention and its Agents row stay, and a waiting agent still reads as waiting. Dock does not go through
  `TabController.apply`.
- A tab in Focus Mode refuses, and so does a tab with no room for another pane at `PaneFloor`, each with a toast.
- `zen pane dock` with no pane docks the caller's own float.

**zen-server.** A terminal's `die_with_parent` is set at creation, and `runtime.rs` ends a child that has it when
the parent's program ends. `terminal.outlive_parent` clears it on a live terminal. The app's own close path reads
the `zen.outlive-parent` label, which `terminal.label` sets. Dock calls the first, sets the second, then moves the
pane, so a refusal leaves the float as it was. A server older than the verb refuses the dock with a message that
says to update it.

## Move Pane to Float

A pane an agent started moves to a float of that agent, over the tab that holds the agent's pane. It is one more
destination of a pane move, `PaneMove.Destination.float`. It takes a docked pane, one started with `zen pane run --tab`,
and either of those in a drawer or Scratch.

- **`PaneFloatMove` decides.** The pane's parent is open in this window, on the same machine, and an agent runs in the
  parent's pane or in one above it. A float with no such agent closes, so the move refuses and says why.
- **The outlive-parent label is cleared.** `terminal.end_with_parent` sets `die_with_parent` again on the live terminal,
  then the app removes `zen.outlive-parent`. The pane closes with its parent again. A server older than the verb
  refuses with a message that says to update it, and the pane stays as it was.
- **The app decides again after the server answers.** A move refused then leaves the pane where it is, and the app sets
  it back to outlive its parent with `terminal.outlive_parent`. If that fails, the refusal says the pane now ends with its
  parent. Dock does the reverse for a float it refuses late.
- **A lost answer is settled by the terminal's record**, when its `die_with_parent` shows the change. Otherwise
  the call may still run, and the message says the pane may already end with its parent.
- **A tab the pane empties closes**, by the rule for any move. When the agent's pane is a drawer or Scratch of that same
  tab, the tab stays and a new shell takes the pane's place.
- **The pane's own floats go with it.** A page is refused.
- **The header has a button** first in its controls, in `pip.enter`. It shows only while the move would be allowed.
- **A second Mac applies it as a move.** The layout lists the pane as a float, so its live surface moves there under
  the same token, and its record says it ends with its parent.

## Keyboard

- **Directional move:** four commands, one per direction, on Command Option Shift arrows. Focus is Command Option
  arrows and resize is Command Control arrows. With a drawer focused, each refuses with a toast.
- **Layout commands:** the five above, in the palette, unbound by default.
- **Move Pane To:** opens the picker.
- **Direct commands,** in the palette, unbound by default: Move Pane to New Tab, Move Pane to Bottom Drawer, Move
  Pane to Right Drawer, Move Pane to Scratch, Move Pane to Tab Layout, Move Pane to Float.
- **Dock Float** is unbound by default and takes a shortcut in Settings. The palette does not list it. Its button
  in the float's header names the shortcut, read from the keymap.
- **Move Tab To:** opens the picker with workspace rows.
- **Move Tab Left and Right** exist. **Move Workspace Up and Down** are new.

Every new chord gets a runbook line, since a chord crosses `KeyInterceptor` before the responder chain.

### The picker

A `PaletteOverlay` subclass, `MovePickerOverlay`, beside `CommandPaletteOverlay`, `RepoPickerOverlay` and
`AgentPickerOverlay`. The palette has no nested step, so this is its own overlay, opened by its own commands, Move
Pane To… and Move Tab To…, both unbound by default.

| Group | Rows for Move Pane To |
| --- | --- |
| This Tab | Tab Layout for a drawer's pane, Bottom Drawer, Right Drawer, Scratch, Float for a pane whose parent agent runs |
| New | New Tab, and New Tab in each other workspace on this machine |
| Tabs | every other tab on this machine, as workspace and tab title, most recent first |

- The pane's current place is not listed, and neither is a place the move would refuse: a new tab for a tab's only
  pane whose tab nothing keeps, Tab Layout when the layout has no room, and a tab in Focus
  Mode or with no room at `PaneFloor`.
- "Most recent" is the order this window last showed its tabs in. It is not saved, so after a launch the tabs not
  yet shown follow in workspace order.
- An occupied drawer or Scratch row reads "Swaps With" and the occupant's name.
- Tabs and workspaces on another machine are left out. A palette row has no disabled state.
- A pane sent to a tab joins the end of that tab's root run. A directional move refines it.
- Typing filters with `FuzzyMatch`, across workspace names and tab titles.
- Move Tab To lists the other workspaces on this machine.

## Mouse

`PaneHeader` is the drag handle. Tiled panes and drawers use it. Floats do not drag: the header of an agent float,
a tool float or Scratch is no drag handle, and neither a float nor Scratch is a drop target. A pane reaches Scratch
by Move Pane to Scratch and leaves it by Move Pane to Tab Layout. A tab chip and a nav workspace row are the handles for a tab and a workspace. Escape
cancels a drag.

| A pane dropped on | Does |
| --- | --- |
| the middle of a tiled pane | swaps the two panes. Every split and ratio stays. A drawer's pane swaps with it too |
| an edge of a tiled pane | splits that pane on that side |
| a divider between two members | joins that run between them |
| an outer edge of the tab's layout | joins the root at full height or width |
| a drawer edge or drawer | moves in, or swaps |
| a tab chip | joins that tab. Holding over the chip shows the tab, so an edge can be picked |
| the empty end of the tab bar | opens a new tab |
| a workspace row in the nav | opens a new tab in that workspace. Holding over the row shows the workspace |

| A tab dropped on | Does |
| --- | --- |
| a gap in the tab bar | reorders |
| a workspace row in the nav | moves to that workspace |

| A workspace dropped on | Does |
| --- | --- |
| a gap in its machine's section | reorders |

**Drop zones in a tab.** The layout takes a drop anywhere in it. Within 20 points of one of its outer edges the
slot is that root edge. Within 20 points of a divider it is that divider. Anywhere else it is the pane under
the pointer. The middle third of its width and of its height swaps the two panes (`PaneSlot.swap`,
`PaneTree.swapping`), for a pane of this tab's layout or of one of its drawers. The rest is the pane's nearest edge, by
the pointer's share of its width and height. The dragged pane's own frame is no
slot, and neither is a slot that would leave every pane where it is.

An open drawer takes a drop anywhere on it. A closed drawer takes it in the outermost 20 points of its edge of the
tab, and there the layout's root edge is the 20 points inside that band. A drawer is no target for its own pane. A
drawer shows a 20 point bar along its edge of the tab, open, hidden or empty. An empty one reads Bottom Drawer or Right
Drawer. One that holds a pane reads Swaps With and the drawer's name. The label sits beside the bar, on an accent fill.

A pane header and a pane's padding do not move the window, in the top row too. The window moves by the sidebar, the
tab bar and the gutter. In the titlebar's strip a `TitlebarStillView` covers each card, because there AppKit ignores
what the card's views answer. Escape during a press on a header ends that press, before the drag begins too.

- **A drop on a slot** places a tiled pane with `PaneCanvasController.place`. A drawer's pane lands there through
  `movePane`, measured with the room its drawer gives back. An offline machine's workspace refuses both, as it
  refuses the keyboard move.
- **A drawer's pane dropped on a swap target** trades places with the tiled pane. It is the tiled pane's move to
  that drawer, so the drawer swap performs it, and focus stays with the dragged pane.
  A pane of another tab, once a hold shows this one, lands through `movePane` too.
- **A drop on a drawer** goes through `movePane`, so the swap, the new shell for a tab's only pane and the refusals
  are the keyboard move's.
- **A tab in Focus Mode refuses a drag** with the Focus Mode toast.
- **Escape goes to the drag first,** before scroll mode, find or a shortcut capture.
- **A layout already short of room refuses every slot,** since no frame can be previewed for it. The keyboard move
  still applies its own rule.

**What a drag shows.** A tooltip follows centered below the pointer through every drag, of a pane, a tab or a workspace:
the icon and the title of what is dragged, and for a pane what its header shows after the name. The dragged pane dims in place, and no area is drawn over it. The panes on screen hold
still until the drop. Each mark means one thing:

- **An area inside a pane** is that part of that pane. An edge drop is the half the dragged pane takes. A swap is the
  whole pane, and names the pane it displaces.
- **A thin line** is where the pane goes in: in the gap between two panes, as long as the divider they share, or
  along an edge of the layout, inside it. It is the insertion line a tab bar or nav reorder shows. It has no label.
- **A thick labeled bar** is a drawer, and only a drawer.
- **A refused drop** keeps its shape in the destructive tone, with the reason as its label. A refused tab chip or
  workspace row has no label.

A workspace row or tab chip that will take the drop highlights. Every color, radius and duration comes from a chrome
token.

**The tab bar and the nav.** `NavDropPlan` decides every drop there.

- **A reorder** lands past each other chip or block whose middle the pointer passed, the rule `WorkspaceTabStrip`
  has (`ReorderSlot`). A drop on the thing's own place does nothing.
- **A press on a chip** selects its tab on the release, when it did not become a drag.
- **A hold** lasts `Motion.dragHold`, 1 second. A pane held over a chip or row shows its tab or workspace. A tab held
  over a row shows that workspace, and a workspace has no hold. A tab with no room for the pane is marked refused and still shows, since its drawers may
  take it. A tab in Focus Mode is marked refused and does not show. Neither does anything on another machine.
- **A tab dropped on a pane, or on the bar of a workspace it is not in,** does nothing. It moves by the row.
- **A new tab in the pane's own workspace** follows the only-pane rule: its row is marked refused, and the bar's empty end takes
  nothing.
- **A drawer's pane dropped on its own tab's chip** moves to the layout.
- **The sidebar and the tab bar cover the panes.** A pane released there never lands in a slot beneath, as under an
  undocked sidebar.
- **A closed workspace's row** drags its block of worktrees, as an open workspace's row does. It takes no drop. In a
  folded section nothing reorders.
- **An offline machine's** tab or workspace refuses the drag with the move's toast.

## Workspace order

- **The workspace list is the one order.** The nav derives each machine's section from the window's list, and the
  layout document stores that list. A restart and a document another Mac wrote both arrange each window by the
  document's list, so a reorder survives a restart and reaches another Mac.
- **A workspace and its worktrees sit together in the list.** One that opens joins after its block's last member. A
  merge moves a worktree opened on another Mac along with a block this Mac moved.
- **The block moves as a unit.** A workspace drags with its worktrees. A closed workspace's block moves only by a drag
  of its row. Move Workspace Up and Down and `workspace.move` take open workspaces.
- **A worktree reorders inside its block.** It moves among the block's worktrees by drag, by Move Workspace Up and
  Down, and by `workspace.move`. It never leaves the block, and it never moves above its workspace.
- **A reorder stays inside one machine's section.**

## zen and the control protocol

| Verb | Arguments |
| --- | --- |
| `pane.move` | a pane, and one of: a direction, a place in a layout, a tab, a new tab with an optional workspace, a drawer edge, Scratch, its agent's float |
| `pane.dock` | a float pane |
| `pane.arrange` | a pane, and one of: flip with an axis, equalize, equalize all |
| `tab.move` | a tab, and one of: a step in the tab bar, a workspace |
| `workspace.move` | a workspace and a step |

`zen pane move`, `zen pane dock`, `zen pane arrange`, `zen tab move` and `zen workspace move` send them. Each
refusal has a code. `docs/control-protocol.md` changes with each verb.

**Every move a person can make, an agent can make.** No move is mouse only or keyboard only: each row of the mouse
tables and each command maps to one of the five verbs. A positional drop maps to `pane.move` with a place in a
layout: a target pane and a side (`beside`), the two neighbors its divider separates (`between`), the pane it trades places with
(`swap`), or a layout edge (`layout_edge`). `zen pane move` spells these `--left-of`, `--right-of`, `--above`,
`--below`, `--between`, `--swap` and `--edge`. Each reaches the `PaneSlot` a drag does and is refused as the drag is. A drawer's or Scratch's pane
goes into the layout at that place.

### The move guide

`zen guide move` is a new `ZenGuide` topic, beside `layout`. It holds what an agent reads before it rearranges
anything:

- the five verbs with one example each, and the refusal codes
- the model: what moves, where it can go, and that a move never crosses a window or a machine
- the size and focus rules, the swap rule for a drawer and Scratch, and what closes when it empties
- how a directional move reads the layout, with the worked example
- how Dock and a move to a float reverse each other, and what each changes about the pane's lifetime
- the conduct rules: move only a pane you started or one the user names, and pass `--focus` only when the user
  asked to see the result. A move by `zen` keeps the user's focus where it is unless `--focus` is passed.

The `layout` guide keeps addressing, closing and worktrees, and its summary drops "arrange". The zen skill's table
gains a row: before you move or rearrange panes, tabs or workspaces, run `zen guide move`. The guide grows with each
ticket that adds a verb, and ticket 12 finishes it. The zen skill names every guide, so its row came with the guide.

## Layout merge

A pane is matched across Macs by its terminal address or page token.

- **A move on one Mac survives.** Inside a tab the merge takes the changed side whole. Across tabs the pane is
  dropped from the source tab and inserted in the target tab.
- **Two Macs rearranging one tab at once:** no pane is lost, and the stored arrangement wins.
- **Two Macs moving one pane to different tabs:** the stored arrangement wins. Without a rule the per-tab merge
  showed the pane, and an agent float that moved with it, in both target tabs. `LayoutMerge.merged` now runs one
  pass after the list merge, `LayoutTabMerge.holdingOnce`: a pane or float pane found in more than one tab stays in
  the tab the stored copy shows it in, or in the first tab that has it when the stored copy has it nowhere. A tab
  the pass leaves with no tiled pane goes, and so does a workspace left with no tab. Drawers are included.
- **Two Macs filling one empty drawer or Scratch at once:** the writing Mac's pane keeps it. The stored pane joins the
  tab's layout, so neither is lost.
- **Two Macs each running a Scratch for one tab:** the tab keeps its own, and the other one found running joins the end
  of the tab's layout, or opens as a tab when the layout has no room.
- **One Mac moving a pane to a drawer or Scratch while the other closes every other tiled pane:** the pane goes back to the
  layout, so the tab and the pane stay.
- **One Mac closing a pane or its tab while the other moves the pane between the layout and a drawer or Scratch:** the close
  stands.
- **Known gap:** a pane moved into a tab the other Mac closed in the same interval is lost from the layout.
- A page counts as moved twice only when the base copy has it, since each Mac mints its own page tokens and two
  new pages can share one.
- **One Mac moving a tab to another workspace:** the tab ends in the target alone. "A second Mac" says how another
  Mac with it open shows the move.
- **One Mac moving a tab while another adds a pane to it:** the merge keeps two tabs under one key. The target
  holds the moved tab. The source holds a tab with only the added pane, so no pane is lost. Tabs merge inside one
  workspace, which never sees the target.

## Tickets

1. **PaneKit: runs and tree operations.** Run flattening and rebuilding, insert an existing leaf at a pane edge, a
   run position or a root edge, remove without closing, the four directional rules, flip, equalize.
   Done when: unit tests cover each rule on the worked example and on a row inside a column inside a row; a flatten
   then rebuild of any tree draws the same frames at gap 0; an insert into n members gives 1/(n+1); a flip mirrors
   weights; each test is shown to fail by breaking its rule in the source, since `bin/red-proof` cannot build a
   test of new API against the merge base.
2. **Directional move and layout commands.** The nine commands in `CommandCatalog`, default chords for the four
   moves, `pane.move` with a direction, `pane.arrange`, the Focus Mode and `PaneFloor` refusals, the keymap
   reference in `docs/config`.
   Done when: each command changes a live tab as ticket 1's rules say; a zoomed tab refuses with a toast; the
   layout a move produces survives a restart; `zen pane move --dir` and `zen pane arrange` answer with the new
   layout or a refusal code; a runbook line exists per chord.
3. **Pane moves between tabs and workspaces.** Another tab, a new tab, another workspace. Floats follow their
   agent's pane. Emptied tabs and workspaces close. `pane.move` with a tab or a new tab.
   Done when: a moved terminal keeps its program and scrollback, and a moved page keeps its session; the last pane
   out closes its tab and the last tab out closes its workspace; a target on another machine is refused; a merge
   test moves a pane across tabs on one side and keeps exactly one copy; a merge test moves one pane to two tabs on
   two sides and the spec records the result.
4. **Drawers** (ZEN-1436). Move in, move out, swap, hidden drawer reveal. `pane.move` with a drawer edge. Move Pane to
   Bottom Drawer and Move Pane to Right Drawer. Move Pane to New Tab shipped with ticket 3.
   Done when: each of tiled and drawer moves to the other, and a drawer to the other drawer; a drop on an occupied one
   leaves the displaced pane in the exact slot the moved pane left, in the same tab and in another; the merge keeps a
   pane in one place when it moved between the tree and a drawer.
   **Scratch** (ZEN-1443). The same moves with Scratch, `pane.move` with Scratch, and Move Pane to Scratch.
   Done when: each of tiled, drawer and Scratch moves to each other; a swap leaves the displaced pane in the exact slot
   the moved pane left; Scratch holding a moved pane survives a restart.
5. **Tab moves.** A tab to another workspace, `tab.move`.
   Done when: a moved tab keeps its drawers, Scratch and floats; the source workspace closes when its last tab
   leaves; a workspace on another machine is refused; after a relaunch a configured source still lacks the tab and
   the target holds it once with no recipe; the source's remaining tabs keep their own recipe tabs.
6. **Workspace order.** The list becomes the order, the `move` guide with its first verb, Move Workspace Up and Down,
   `workspace.move`.
   Done when: a reorder moves the block with its worktrees; it stops at the section's ends; the order survives a
   restart and a merge with another Mac's reorder.
7. **The picker.** The `PaletteOverlay` subclass, Move Pane To and Move Tab To.
   Done when: every row performs its move; the current place and other machines are absent; an occupied drawer or
   Scratch row names what it swaps with; the tooltip or hint that names a shortcut reads it from the keymap.
8. **Pane drag.** The `PaneHeader` handle on tiled panes and drawers, the drop zones in a tab, the drawer targets, the
   preview, Escape. Floats and Scratch take no part in a drag.
   Done when: each row of the pane table that stays inside one tab works by mouse; the preview frame equals the
   frame the pane takes; a refused target shows no preview; a runbook covers the zones and the preview.
9. **Tab bar and nav drags.** Tab reorder with `WorkspaceTabStrip`'s drag, a pane or tab held over a chip or a
   workspace row, workspace reorder.
   Done when: each remaining row of the three tables works by mouse; holding over a chip or row shows it; a tab
   dropped on a pane does nothing; a workspace cannot be dropped outside its section.
10. **zen-server: clear die with parent.** A verb that lets a live terminal outlive its parent.
    Done when: a child cleared this way keeps running after its parent's program ends; a child not cleared still
    ends; an older server's refusal is reported.
11. **Dock.** Dock Float, its header button and `pane.dock`, handing the float's live surface to the tree.
    Done when: a docked float is a tiled pane at the end of the root run; it survives its parent's pane closing
    and its parent agent ending; its notes still reach a live parent; a float on another machine is refused; the
    zen guide for helpers names it.
12. **The move guide.** The rest of the `move` topic in `ZenGuide`, and
    `pane.move` with a target pane and a side, a run position or a root edge.
    Done when: `zen guide` lists `move`; every row of the mouse tables and every command in this spec has a `zen`
    example in the guide that runs against a live build; an agent given only the guide rearranges the worked
    example into a stated layout; a `zen` move leaves the user's focus alone without `--focus`.

Tickets 1 to 7 give the whole feature to the keyboard and to `zen`. Tickets 8 and 9 add the mouse. Tickets 10 and
11 depend on nothing else here. Ticket 6 creates the guide with `workspace.move`, and each other ticket adds its own
verbs.
