# Panes, tabs, workspaces and windows

Who owns what in a window, and the rules that keep a program running while its pane moves.

| Type | Owns |
| --- | --- |
| `WindowController` | one window: its workspaces, toasts, tool floats, tab bar, dock and the one card slot |
| `WorkspaceController` | one workspace: its tab order and tabs |
| `TabController` | one tab: its tiled panes, two drawers, float panes and page floats |
| `PaneCanvasController` | the tiled panes of a tab, and each pane's record |
| `PaneTree` in `PaneKit` | the tree as a value, with no AppKit. Its rules are in `zenterm-core` |

## Panes

- **A running program survives every change to the layout.** A change moves the pane's view and never rebuilds it. To move a pane to another tab, use `release` and `receive`, which carry it as a `PaneInTransit`.
- **Every way to move a pane ends in the same call,** so a drag, a shortcut and `zen` refuse the same things. Add a new way on top of `movePane`, `moveTab` or `rearrange`.
- **A pane never goes under `PaneFloor`.** A split or move that would do that is refused. A window or drawer that squeezes panes never grows the window back.
- **Detach a hidden drawer, never set `isHidden`.** A view of zero size resizes its program to zero columns and crashes it.
- **A terminal, a header and a pane's padding must not drag the window.** AppKit ignores that inside the title bar, so `HostWindow` covers the cards that reach into it.

## Tabs and workspaces

- **A tab id is unique in its window, not in the app.** The pair of window and tab names a notification.
- **Look a tab up in every workspace.** Callbacks keep arriving while its workspace is in the background. Reading only the active workspace fails with no error. The tab bar is the one reader of the active one.
- **`activate(_:)` is the one way to switch workspace,** and `closeWorkspace` the one way to close it.
- **The same verb serves the app and `zen`.** `openTab`, `appendWorkspace` and `removeTab` change nothing on screen. The app's own wrapper then selects and shows.
- **A new tab starts at the size it will show at,** before it is on screen. Otherwise its programs draw at Ghostty's default size.
- **A workspace is a folder on one machine.** The same path on another machine is another workspace, and never resolves to this Mac's config, worktrees or git state.
- **Workspace order is worked out from the list each time.** `WorkspaceOrder` is the one source for the sidebar, its numbers and the shortcuts. `navigableWorkspaces` skips folded and closed rows. `zen list` doesn't.
- **An empty machine shows a stand-in workspace** with no tabs, which is never saved. `KeyAction.worksOnEmptyMachine` lists what runs there.
- **One window can't reach another.** It asks through closures `AppDelegate` fills in.
- **`tearDown()` cancels a shortcut being recorded.** One left armed takes every key in the app.

## Child panes

A pane `zen pane run` starts has a parent, stored as labels on its terminal. Read them from the labels, never from the server's own parent field.

- **Closing a parent closes its children in every window,** one turn later, because the release lands while a canvas is being rebuilt.
- **A close question counts the children first,** in every window.
- **A float pane closes when no live agent is left above it,** since its agent's row is the only way to reach it. Docking one tells the server first, so a refusal changes nothing.

## Focus and what is in front

- **`TabController.focusedPanel` says what has focus.** The sidebar takes the keyboard without changing it, which is how Esc returns to the right pane.
- **Back to front:** panes, tool float, tab bar, sidebar, toasts, card. A card owns the keyboard, so it is above toasts.
- **A toast never takes the keyboard.**
- **The sidebar's hover reveal tests for what covers it.** Tracking ignores what is painted on top.
- **AppKit puts the window buttons back** on a resize, a title change, a hide and more. `HostWindow` places them again each time.

## Closures and lists

- **A closure captures an id, never an object.**
- **Palette rows are reused,** so a row never stores its index.
- **Swift's sort isn't stable.** Sort by order, then by position.
- **`HostWindow.isReleasedWhenClosed` stays false,** or closing one crashes.
