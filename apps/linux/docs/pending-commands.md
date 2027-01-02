# Pending commands

Commands the Mac has and the Linux app doesn't. This page holds the plan for each. `linux_parity` in the core's `commands.rs` holds the list itself and names each plan, with `Undecided` for no plan. The app refuses a pending command by name.

56 of 113 commands are pending. **New Mac features stay paused until 10 or fewer are.** The count only goes down: a new Mac command ships with its Linux half, or takes the place of one that is pending.

**Waits for a rule** means the rule is still in the Mac's Swift, and moves to the core before Linux uses it. `core/ownership.json` has its row. **No plan** means nobody has decided how or when.

| Commands | Plan |
| --- | --- |
| `MovePaneTo`, `MoveTabTo`, `MovePaneToNewTab`, `MovePaneToBottomDrawer`, `MovePaneToRightDrawer`, `MovePaneToScratch`, `MovePaneToLayout` | Waits for where a pane may move |
| `DockFloat`, `MovePaneToFloat` | Waits for docking a float and moving it back. `zen pane dock` and the header's button work today |
| `ToggleToolFloat`, `NewToolFloat`, `EditToolFloat` | Waits for how a tool float starts, hides and refuses. The palette opens tool floats from the config file today |
| `MoveWorkspaceUp`, `MoveWorkspaceDown` | Waits for workspace and machine order |
| `AddMachine`, `MachineReconnect`, `MachineLogIn`, `MachineUpdate` | Waits for what each machine state offers. The cards to add and log in have no plan |
| `SetFavorite` | Waits for the palette's command list |
| `OpenPage`, `ClearPageHistory` | No plan. Pages open from a pane's address field and from `zen` today |
| `CheckForUpdates` | Comes with [the release](../../../planning/specs/linux-release.md) |
| `KeepAwake`, `KeepAwakeOff`, `KeepAwakeUntilAgentsFinish`, `KeepAwakeForOneHour`, `KeepAwakeDisplay` | No date. It will hold the desktop awake through `systemd-inhibit` or D-Bus |
| `CreateWorktree`, `RemoveWorktree` | No plan. The app refuses `worktree.open` and `worktree.close` from `zen` too |
| `OpenSettings`, `ReportIssue` | No plan. Settings are changed in the config file |
| `ToggleSearch`, `SearchNext`, `SearchPrevious`, `SearchSelection` | No plan. Ghostty does the searching on the Mac |
| `ToggleScrollMode`, `ScrollToTop`, `ScrollToBottom`, `ScrollPageUp`, `ScrollPageDown`, `ScrollToSelection`, `JumpToPreviousPrompt`, `JumpToNextPrompt` | No plan |
| `IncreaseFontSize`, `DecreaseFontSize`, `ResetFontSize` | No plan |
| `ClearScreen`, `SelectAll`, `PasteSelection`, `WriteScreenFile`, `WriteScreenFileCopy`, `WriteScreenFileOpen` | No plan |
| `DismissToast`, `DismissAllToasts` | No plan. Linux sends desktop notifications and has no toasts |
| `PeekSidebar`, `NewWindow` | No plan |

Features that aren't commands aren't counted here. The cursor trail and onboarding are two the Mac has and Linux doesn't, and neither has a plan.
