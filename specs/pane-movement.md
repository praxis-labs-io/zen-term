# Pane and tab movement

## Status

In flight. This spec defines the first shippable movement model for live panes and
whole tabs. The implementation must update this file when the model changes.

## Problem

ZenTerm can focus panes, resize them, reorder tabs within a workspace, and create
terminals as splits, tabs or floats. It cannot move an existing live pane to a new
place. It cannot promote a tab-owned float into a tiled pane or tab.

Movement must be a transfer of an existing surface, not a close followed by a new
launch. A running shell, web page, agent, scrollback, title, token and process
lifecycle must survive the move.

## Decisions

1. **Move preserves identity.** A successful move keeps the pane token, terminal
   address, live terminal or web surface, process, scrollback, title, agent state,
   parent relationship and attention state.
2. **Focus and move are separate.** Existing directional commands remain named
   `Focus Pane Left`, `Focus Pane Right`, `Focus Pane Up` and `Focus Pane Down`.
   Movement uses explicit `Move` commands.
3. **A move is validated before mutation.** Source and destination are resolved,
   the resulting layout is checked, and only then are source removal and
   destination insertion committed. A refusal leaves the layout unchanged.
4. **Keyboard pane movement swaps.** A directional move swaps the selected pane
   with the nearest pane in that direction. The moved pane remains focused.
5. **Pointer movement uses drop intent.** Dropping in the center of a pane swaps.
   Dropping in an outer edge zone inserts beside that pane. The preview shows the
   exact resulting side before release.
6. **Cross-tab pane movement is explicit.** A pane can move to an existing tab or
   to a new tab. The destination tab is shown before confirmation and the moved
   pane is focused after the transfer.
7. **Tab reorder stays local.** Move Tab Left and Move Tab Right continue to reorder
   tabs inside their current workspace. Cross-workspace tab moves are not part of
   the first slice.
8. **Terminal floats can be promoted.** A tab-owned terminal float can move into a
   tiled destination or a new tab. The float closes only after the destination
   accepts the live surface.
9. **Tool floats are not panes.** Configured tool floats and Scratch keep their
   current toggle and lifetime semantics. They do not participate in the first
   movement slice.
10. **Movement does not silently change ownership.** Moving a pane changes its
    layout location, but does not change its logical parent or agent lifetime.
11. **Detachment is an explicit operation.** A pane may be detached from its logical
    parent as part of the movement flow. Detachment clears the parent relationship,
    makes the pane outlive that parent, and transfers responsibility for cleanup to
    its destination tab. It never happens as a side effect of an ordinary move.
12. **No implicit empty-container repair.** A move that would leave an invalid tab,
    workspace or window is refused. The first implementation does not create a
    replacement shell or silently close the source container.
12. **Focus Mode blocks movement.** Movement is disabled while the source or
    destination tab is in Focus Mode.

## User model

### Pane movement inside a tab

The focused pane receives a rebindable action:

- Move Pane Left
- Move Pane Right
- Move Pane Up
- Move Pane Down

The action finds the nearest pane in that direction and swaps the two leaves in the
split tree. If no pane exists in that direction, the action does nothing and emits
no toast.

The command palette also exposes **Move Pane…**. It opens a destination list with
pane names and positions. Selecting a pane opens a placement choice:

- Swap With Pane
- Insert Left
- Insert Right
- Insert Above
- Insert Below

The first release may expose only Swap With Pane for keyboard movement. Pointer
edge drops expose insertion because the drop position supplies the intent.

### Pane movement between tabs

The pane header and command palette expose:

- Move Pane to Tab…
- Move Pane to New Tab

The destination picker lists tabs in the current workspace, including tab title and
pane count. A destination preview shows the pane's final location. The source pane
is removed only after the destination can accept it. The moved pane is focused in
the destination tab.

A tab that would become empty is not a valid destination state. The move is refused
before mutation and explains that the source tab must keep a pane.

### Float promotion

A tab-owned terminal float's header has a **Move** control with:

- Move to Pane…
- Move to New Tab
- Cancel

Move to Pane uses the same destination and drop preview as a tiled pane. The float
remains visible until the destination commits. The terminal surface is transferred,
not restarted. The float's temporary presentation state ends after success.

Configured tool floats and Scratch do not show this control.

For a pane with a parent, the move flow also offers **Detach From Parent**. It is a
separate, consequential choice. The confirmation states that the pane will stay open
when its parent exits. After detachment, the pane has no parent and is cleaned up by
its destination tab or by an explicit close.

### Tab movement

Move Tab Left and Move Tab Right remain unchanged and continue to operate within
the current workspace. A live tab drag may be added as a second interaction for the
same operation, using the existing tab reorder primitive and keeping the tab active.

Moving a whole tab to another workspace is deferred. The first movement release
must not imply that a tab can cross workspaces.

## Interaction design

### Drag preview

- Drag starts from the pane header, not the terminal surface, so terminal mouse
  reporting remains untouched.
- A center drop target is a swap target.
- An outer quarter is an insertion target.
- The preview uses the pane focus accent and existing surface elevation tokens.
- Escape cancels the drag and restores the original layout.
- The source retains its identity while dragging and does not close or disappear.
- A drop on an invalid target is rejected without a layout change.

The same preview applies when a float is promoted to a tiled pane.

### Accessibility

Every movement action has a text command and a VoiceOver label. The destination
picker names the source and destination, for example:

> Move api to Tests, beside logs

The result announcement names the destination and preserves the pane title. No
movement depends on hover, color or a pointer-only affordance.

### Errors and disabled states

Controls are disabled when the operation cannot act, including:

- no valid pane in the requested direction;
- Focus Mode active;
- source is a configured tool float or Scratch;
- destination is the source itself;
- destination is in another window or machine;
- source would leave an invalid empty tab;
- detachment would leave a child relationship inconsistent;
- source or destination is unavailable during teardown or layout restore.

Protocol callers receive structured errors. UI callers see a concise message only
for an attempted operation that was enabled and became invalid before commit.

## Model and layout

### Pane tree

PaneTree gains transfer operations that preserve leaf identity:

- swap two leaves;
- insert a leaf beside a target on a selected side;
- remove a leaf while collapsing its parent;
- validate minimum split sizes and tree invariants before commit.

The operation must preserve unaffected split ratios. The destination tree is built
before the source tree is committed. PaneCanvasController keeps the existing
surface registry entry and reconciles the view at the new location.

### Cross-tab transfer

WindowController owns one transaction spanning source and destination tabs:

1. Resolve both tabs and the source pane.
2. Reject unsupported ownership, Focus Mode and empty-source outcomes.
3. Build destination and source trees without ending the surface.
4. Update pane records, tab membership, navigation return state and focus.
5. Commit both layout documents through the existing layout-change path.
6. Focus the moved pane and announce the destination.

A failed step leaves both tabs unchanged.

### Float transfer

PaneFloats transfers the existing surface into the destination tab's pane tree.
The transfer must not call the normal close path, because normal close ends the
terminal and its children. The float record is removed only after the destination
has registered the surface.

The terminal's operating-system process remains unchanged. The logical pane parent
may be cleared only by an explicit detach operation. The server labels and app layout
records must agree before the move is reported as successful.

## Creation surfaces for zen

The current `zen` CLI can open split panes, tabs and web panes, but it cannot create
or run a program in a bottom or right drawer. It can toggle configured actions, but
it has no first-class Scratch command or a way to create Scratch for a specific tab.
Movement and agent workflows need these surfaces as explicit destinations.

Add:

```text
zen pane run --drawer bottom|right [--pane <pane>] [--name <name>] <command>
zen scratch open [--pane <pane>] [--focus]
zen scratch close [--pane <pane>]
```

`--drawer` is exclusive with `--split`, `--float` and `--tab`. It creates the
requested drawer in the target pane's tab and runs the command there. A drawer is
not a split destination and cannot be moved into the pane tree by this feature.

Scratch remains a singleton tab-owned tool surface. `zen scratch open` creates or
shows that tab's Scratch and focuses it when requested. It is idempotent: opening
an existing Scratch does not launch a second process. Scratch is not a movable pane
and does not participate in pane promotion.

Add matching control-protocol commands `drawer.open`, `scratch.open` and
`scratch.close`. Return the resulting pane listing, including its drawer or float
classification, so agents can address the created surface. Reuse the existing
lifecycle and close refusal rules.

## zen CLI and control protocol

Add these commands:

```text
zen pane move [<pane>] --target <pane> --placement swap|left|right|above|below
zen pane move [<pane>] --tab <tab> [--placement main|right|down]
zen pane move [<pane>] --new-tab [--placement main|right|down]
zen tab move [<tab>] --left|--right
```

The exact flag spelling may follow the existing ArgumentParser conventions, but a
move must name one source and one destination mode. It must not overload `pane`
to mean both source and target.

Add protocol commands:

```text
pane.move
 tab.move
```

`pane.move` carries a source pane, an optional target pane, a placement, an
optional destination tab and an optional focus flag. It returns the pane token,
its resulting tab address and bounds when the app can provide them.

`tab.move` carries a source tab and a signed local order delta or an explicit local
index. It returns the tab address and resulting index.

The protocol keeps version 1. Unknown commands remain the compatibility response
for older apps. Cross-window, cross-machine and cross-workspace moves are rejected
as unsupported rather than partially applied.

## Testing

### Logic tests

- nearest directional swap chooses the expected pane;
- no neighbor is a no-op;
- center drop swaps;
- edge drop inserts on the requested side;
- nested trees preserve unaffected ratios;
- removal collapses only the source's ancestors;
- invalid trees and insufficient space refuse without mutation;
- source and destination cannot be the same pane;
- moving a running terminal preserves surface identity and parent;
- moving a web pane preserves page identity and history;
- moving a float promotes the same surface and removes the float only after commit;
- an empty source tab is refused;
- Focus Mode is refused;
- tab reorder remains active and keeps the selected tab active.

### Wiring tests

One real-window event test proves each new path reaches its action:

- pane header Move control;
- pane drag and edge preview;
- command palette Move Pane;
- destination picker selection;
- float Move control;
- live tab drag, if shipped in the same slice.

All remaining behavior tests run without a window. Add tests for palette labels,
VoiceOver labels, shortcut lookup, and disabled states.

### Protocol tests

- command parsing and malformed arguments;
- source and destination resolution by token and name;
- ambiguous and missing targets;
- refusal with zero mutation;
- returned pane and tab addresses;
- app-required behavior and no-app exit behavior;
- one socket-to-responder test per command.

### Persistence tests

- capture after a move contains exactly one copy of the moved terminal;
- relaunch restores the moved pane in its destination;
- a float promotion restores as a tiled pane;
- layout merge does not resurrect the source copy;
- a failed label or layout write does not report success.

## Implementation slices

### Slice 1: same-tab pane moves

Done when directional swaps, destination picker swaps and edge-drop insertion work
for tiled terminal and web panes, preserve identity, save correctly and pass the
window wiring tests.

### Slice 2: cross-tab moves and float promotion

Done when a pane can move to an existing or new tab, a tab-owned terminal float can
promote to a pane, focus and persistence work, and configured tool floats remain
unchanged.

### Slice 3: zen CLI and protocol

Done when `zen pane move` and `zen tab move` use the same transaction as the UI,
return stable results, document refusal behavior and pass socket coverage.

### Deferred

Cross-workspace, cross-window and cross-machine moves; tab tear-out into a new
window; changes to the operating-system process parent; tool-float and Scratch
movement; and automatic replacement of an emptied source container. Explicit logical
pane detachment is included in Slice 2.

## References

- `docs/design-system.md`
- `docs/swift-conventions.md`
- `docs/control-protocol.md`
- Herdr desktop movement: local Herdr checkout, pane drag and `pane.swap` paths
- Herdr TUI movement: <https://herdr.dev/tui/docs/keyboard/>
- Herdr CLI: <https://herdr.dev/tui/docs/cli-reference/#panes>
- Ghostty split transfer: vendored Ghostty source and its macOS split drag behavior
