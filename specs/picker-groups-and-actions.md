# Picker groups and actions menu

## Status

In flight. A ticket's pull request updates this file when the code departs from it.
Delete it when the epic ships, after moving anything architectural to
`docs/architecture.md`.

Boards: the ZenTerm Designs canvas, Workspace Picker page (`workspace-picker-groups/`)
and Command Palette page (`palette-actions/`). A board is a sketch. These decisions and
the existing primitives win over it.

## Problem

The workspace picker has no headings, and open worktrees and closed worktrees fill its
list. With a workspace on another machine in focus, it offers no way to make a new
workspace on This Mac. Search puts Add Workspace… last. The bar has no room for more
shortcuts.

## Decisions

### Groups

1. The list uses the command palette's section headers (`PaletteSectionHeader`).
2. The first group is New. It has one New Workspace row for every connected machine, This
   Mac included, then Add Workspace…. The New Workspace shortcut shows on the row for the
   machine in focus.
3. One group per machine follows, This Mac first. Machines never fold. A machine that is
   offline still lists its open workspaces.
4. There is no separate group for workspaces that are not in the config, and no
   "Unsaved" label. They sit in their machine's group.
5. In a machine's group, open workspaces come first in sidebar order. The current one
   keeps its sidebar place among them. Workspaces open in other windows come next, then
   closed ones in config order.
6. A configured workspace opens only on the machine it is configured for.
7. The picker opens with the most likely switch selected, never a New row and never the
   current workspace. When the current one is the only one, New Workspace for the machine
   in focus is selected.
8. The list keeps the 320 pt maximum height the other pickers have.

### Worktrees

9. Closed worktrees fold under their workspace, which shows their count. Open worktrees
   stay visible outside the fold. Every open of the picker starts folded.
10. Tab folds and unfolds the selected workspace. On a worktree, it folds the group and
    selects the workspace. Clicking the count does the same. Left and Right always move
    the text cursor.
11. The bar shows Show Worktrees or Hide Worktrees with the Tab keycap, only where
    there are worktrees to fold or a failed read to show.
12. A worktree's title is its branch name. A worktree the user renamed shows that name,
    with its branch at the right, as the sidebar does.

### Search

13. While searching there is one New Workspace row, for the machine in focus.
14. Add Workspace… shows only when the query matches it, at the top beside New
    Workspace. It is never last.
15. A query that matches a worktree unfolds that group to its matches. A query that
    matches only the workspace's name leaves it folded, and Tab opens it.

### Actions menu

16. Command-K opens a menu at the bottom right, above the bar, titled with the row's
    name. The workspace picker and the command palette have it. It is built once in the
    shell the pickers share, on the sidebar's row menu. Escape closes only the menu. The picker claims Command-K while it is open,
    because it is Clear Screen elsewhere.
17. The bar shows the Return action, the fold action where it applies, and Actions.
    A row whose only action is Return shows no Actions. Every shortcut still works from
    the list without the menu.
18. Menus by row, in order. A slash separates groups:
    - Open workspace: Switch, Show or Hide Worktrees, New Worktree… / Rename
      Workspace…, Close Workspace.
    - Closed workspace: Open, Show or Hide Worktrees, New Worktree….
    - Worktree: Switch or Open, New Worktree… / Remove Worktree… (destructive).
    - Workspace open in another window: the open workspace's menu without Rename and Close.
    - Open worktree whose folder is gone: Close Workspace.
    - Command: Run, Favorite or Unfavorite, Change Shortcut…. A tool float from
      the config adds Edit Tool Float…. Scratch does not. Machine actions and typed
      addresses show no Actions.
19. Change Shortcut… records in place. The palette stays open, the shared recorder
    (`ShortcutCapture`) opens beside the command's row, and the row shows the new shortcut
    once it is saved. It never opens Settings. It saves by the same rules Settings does:
    refusals, clear, and reset to default. A tool float from the config records too, but
    its shortcut cannot be cleared or reset, because a float requires one and has no default.
    A refusal or a failed save shows in the recorder, here and in Settings.

### Agent picker

23. The agent picker has no menu. Its bar shows Focus, then Close with the Close Pane
    shortcut from the keymap. Close ends the selected agent and keeps the picker open. It
    asks first in the cases the sidebar's Close does, over the picker. An agent that cannot
    close, such as one in a drawer, shows Focus alone.

### Favorite commands

20. A Favorites group leads the command palette, in the order the commands were added. It
    is hidden while empty. A favorite leaves its usual group, so no command is listed
    twice. Search ranking does not change.
21. Favorites are saved in the config, under a command's action name or a tool float's id.
    A favorite whose command is not available now is hidden and kept. Machine actions and
    typed addresses have no lasting name, so they cannot be favorites.
    Renaming a tool float in its form keeps it a favorite.

### Loading and errors

22. A folded workspace whose worktrees are loading or could not be read says so without
    being unfolded. Tab on a failed one shows a row that says so, and Return there retries
    that workspace. A failed read is never remembered as no worktrees.

## Tickets

Done-when lines live on each ticket. Tickets in a round build side by side. A round starts
when the tickets it needs are merged.

| Round | Ticket | Change | Needs |
| --- | --- | --- | --- |
| 1 | ZEN-770 | Group the workspace picker by machine | |
| 1 | ZEN-1368 | Shared actions menu, first in the command palette | |
| 1 | ZEN-1370 | Shared shortcut recorder | |
| 2 | ZEN-1369 | Fold closed worktrees | ZEN-770 |
| 2 | ZEN-1372 | Close an agent from the agent picker | ZEN-1368 |
| 2 | ZEN-1371 | Change Shortcut… in the command palette | ZEN-1368, ZEN-1370 |
| 3 | ZEN-693 | Actions menu in the workspace picker | ZEN-1368, ZEN-1369 |
| 3 | ZEN-1373 | Favorite commands | ZEN-1371 |
| 4 | ZEN-694 | Loading and read failures | ZEN-1369, ZEN-693 |
