# Agent work

The plan for the Agent work epic. An agent's work is the pull requests, test runs, builds, dev servers and links it produces. ZenTerm shows that work under the agent in the sidebar, in the pane header, in a work card and in toasts.

Designs: the agent-work page of [ZenTerm Designs](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5), Final row. The boards are sketches. Build from the primitives and tokens.

## Decisions

### Lifetime

- A finished row stays until the next run of the same name replaces it, `zen work remove` removes it, or its agent exits. No timers.
- A merged pull request stays in faint ink until its worktree is removed.
- Links leave when their agent exits. A new agent in the same shell starts clean.
- Run Again and Restart exist only while the parent agent lives. The rerun starts as that agent's child and replaces the same name.

### State and the dot

- The dot shows state, not unread. There is no seen flag.
- The header dot is the worst current state. It is blocked while anything failed, until a replacing run, a passing poll or a removal clears it. It is live while anything runs.
- When everything finished cleanly, the header shows the button with no dot. This is tentative: check it in a dev build.
- A pane with only links shows the button with no dot.
- Agent state alone drives the tab slot and the agent picker. Work never rolls up there.
- Workspace and worktree rows show nothing. They hold several tabs of work.

### Kinds

- Never guess a kind. An untagged run shows as a generic run row. The zen skill tells agents to pass `--kind`.
- A build shows a fraction when OSC 9;4 sends a percent, through ProgressBar. Otherwise it shows a sweep.
- No live test counts in v1. A run shows a spinner and elapsed time. The agent reports counts and failure names after exit with `zen work progress`. No output parsers in v1.
- After exit, Open Output opens the saved output file. Panes still close on exit.
- A server is Ready when a port listens. Not Answering is dropped.

### Toasts

- The first observation after launch is a baseline and never toasts.
- Test Run Failed, with the message "<command> exited with code N."
- A failed build replaces the completion card with Build Failed. A successful build raises no new toast.
- Server Stopped on any exit ZenTerm did not cause, 0 included. Never on 130 or 143.
- Pull request toasts fire once per head commit and check.

### Pull requests

- ZenTerm finds the pull request of every worktree branch, like lazygit. One `gh api graphql` call per repo, one `pullRequests(headRefName:)` alias per branch, about 1 rate-limit point. Merged and closed pull requests are included. Fork pull requests are filtered out with `isCrossRepository`.
- It polls in the background every 2 minutes, and at once when a window comes forward.
- A found pull request shows under every root agent whose folder is in the worktree. With no agent there, it shows nowhere.
- Green with no review request is Checks Passed. Waiting on Review needs a pending request.
- Changes Requested from any author counts. Approvals count only from people.
- Optional failing checks are red and toast the same as required ones. The toast names the check.
- `mergeStateStatus` comes in the same query. Approved splits into can merge and cannot merge, with the reason.
- `zen wait --work pr:N` answers when every check concludes. `--until review|approved|merged` waits longer. A closed pull request always answers.

### Links

- Four kinds: design, ticket, preview, document. A link with no kind gets the plain link icon.
- 20 links per pane. The 21st is refused, naming the cap. URLs up to 2,048 bytes, http and https only, checked in the app.
- Dedupe by title. The same URL under a new title renames the row.
- The second line comes from `--note`.
- A link opens only on a click or Return. Nothing opens on attach.
- Preview discovery from GitHub Deployments comes later. Never a text scan.

### The card and the keyboard

- The Open Agent Card command opens the focused pane's card. Command-I by default, with a palette entry and a keymap entry.
- A pointer open is non-key and closes on leave. A keyboard open is key, and Escape returns focus to the pane it came from.
- Work rows take arrow focus like run rows. Return opens the card at that item. On a link row, Return opens the link, and so does a click.

## The model

| Kind | Owner | Persisted |
| --- | --- | --- |
| Run: test, build, server | The caller's record, pointing at the run pane's token and name | Identity and the finished outcome |
| Link | The caller's record | In full |
| Attached pull request (`zen work pr 565`) | The caller's record, holding the number | The number |
| Found pull request | An app-wide store keyed by worktree folder | No. The next poll rediscovers it |

- A run lives on the caller's record because the run pane closes when its program exits (`ControlResponder+Run.swift:28`).
- An item's id is `kind:key`: `pr:565`, `test:tests`, `link:Design`. `zen work remove` takes the same id.
- `LayoutDocument.Record` gains an optional `work` field. The schema stays 1.
- In-flight progress is never encoded, so a progress tick is not a layout change.
- A running item whose pane did not reattach restores as stopped.
- A helper's work shows in its parent's card.

### Gaps in today's code

- `Record.init?` drops a record with no name or parent (`LayoutDocument.swift:90`). Include `work` in that guard.
- A record change does not write the layout (`TabController.swift:449`). A work change must, coalesced.
- Restore clears the record of a pane whose program is gone (`LayoutRestore.swift:200`). Links go with it, which matches the lifetime rule.
- An indeterminate OSC 9;4 from any pane marks it as an agent (`WindowController.swift:4263`). This must be fixed before run panes surface 9;4.
- `--output` is refused without `--wait` (`ControlResponder+Run.swift:12`). Servers need it as the ready needle.
- `LaunchedPaneExits` is in memory and keeps 64. A finished run must be copied onto the caller's record at exit.
- The installed app's PATH has no gh, so gh exits 127. A signed-out gh exits 4.
- `PaneHeader.controls` is fixed at init, and the narrow collapse counts every control. The work button needs both to count shown buttons.

## Protocol

New commands are additive, and protocol version 1 holds. New commands, not new arguments, because the protocol ignores unknown arguments: an older app answers `unknown_command` instead of running the wrong thing.

| Command | zen | Answers |
| --- | --- | --- |
| `work.attach` | `zen work pr <n>`, `zen work link <title> <url> [--kind K] [--note T]` | the item |
| `work.progress` | `zen work progress [--passed N] [--failed N] [--total N] [--failed-name X]... [--warnings N]` | `{}` |
| `work.list` | `zen work list [--pane P]` | the items, found pull requests included |
| `work.remove` | `zen work remove <id> [--pane P]` | `{}` |
| `work.wait` | `zen wait --work <id> [--until U] [--timeout S]` | the item, or a timeout |
| `pane.run` gains `kind` | `zen pane run --kind test\|build\|server` | as today |

- `zen wait --work` exits 0 on a passing outcome, 4 on a failure and 5 on a timeout, the same as `zen wait`.
- `list` and `pane.get` gain a `work` field.
- The `work.progress` flags come from the reports and are not confirmed yet.

## Tickets

Each ticket is one pull request. The Linear ids get added here once the tickets are filed.

| # | Ticket | Depends on |
| --- | --- | --- |
| 1 | Keep each agent's work on its pane record, with a run's kind, command, folder and start time, saved with the layout | |
| 2 | Add `zen work`, `zen wait --work` and `--kind` on `pane.run` | 1 |
| 3 | Add ProgressBar and ProgressRing, a status lead on ListRow, and an origin on springScaleFade | |
| 4 | Nest work rows under agents in the sidebar, with arrow focus | 1, 3 |
| 5 | Add the work button, readout and dot rules to the pane header | 4, 6 |
| 6 | Open the agent work card from the sidebar and with Command-I | 3, 4 |
| 7 | Raise toasts on work changes, with launch as a baseline | 1 |
| 8 | Attach links with a kind, a note, a cap and dedupe by title, and teach the zen skill | 2 |
| 9 | Show links in the sidebar and the card | 4, 6, 8 |
| 10 | Find gh, report whether it is signed in, and watch each worktree's pull request | |
| 11 | Show the pull request under each agent and in the card | 4, 6, 10 |
| 12 | Raise pull request toasts once per commit and check | 7, 10 |
| 13 | Attach a pull request by number and wait on it | 2, 10 |
| 14 | Keep a test run's outcome after its pane closes, and raise Test Run Failed | 2, 4, 7 |
| 15 | Let the agent report counts, failures and warnings after a run | 2, 14 |
| 16 | Route a run pane's 9;4 progress to its work, and stop it marking the pane an agent | 1 |
| 17 | Builds: keep the outcome, show the rows and readout, and replace the completion card with Build Failed | 14, 16 |
| 18 | Mark a run as a server, let `--output` work without `--wait`, and find its ports off the main thread | 2 |
| 19 | Show servers in the row, header and card, with Ready and the primary port | 5, 6, 18 |
| 20 | Keep an exited server's row, and raise Server Stopped | 7, 19 |
| 21 | Add Stop, Open Output, Run Again and Restart while the agent lives | 14, 17, 20 |
| 22 | Reattach servers after a relaunch | 18, 20 |

Tickets 1, 3, 10 and 16 start at once. After 6, the kinds run as parallel tracks: links (8, 9), pull requests (11 to 13), tests and builds (14, 15, 17), servers (18 to 20, 22).

### Done when

1. A pane's record holds its work items. A run records its kind, command, folder and start time. The layout writes when an outcome changes, not on a progress tick. An old layout document decodes. A record with work and no name or parent survives a round trip. A running item with a dead pane restores as stopped.
2. Each command in the Protocol table round-trips through the store. An older app answers `unknown_command`. `docs/control-protocol.md` describes every command.
3. ProgressBar is a shared primitive with tone and linear motion, and the update card uses it. ProgressRing exists. `ListRow` takes a status lead. `springScaleFade` takes an origin and `ListPopover` scales from its trigger. Each shows in the Component Gallery.
4. Work rows nest under their agent and take arrow focus. Run panes enrich their existing process row, with no second row type. Renders coalesce to 0.25 s. One window test drives a row's click path.
5. The header shows the work button only when the pane has work, with the dot rules above. A blocked dot shows while the header is unfocused. The button survives the narrow collapse. The run readout takes the path's place. One window test drives the button.
6. A click on a work row, the header button or Command-I opens the card. Pointer opens are non-key, keyboard opens are key, and Escape returns focus. Command-I is in the keymap and the palette, and tooltips read the shortcut from the keymap. A helper's work shows in its parent's card.
7. Work transitions raise toasts in the window that owns the pane. The first observation after launch never toasts. The detector is tested without a window.
8. `zen work link` validates scheme, length and count in the app, dedupes by title and stores the note. The zen skill tells agents to name their links and kinds, and `shipped-digests.txt` is updated.
9. Links show under the agent and in the card with their kind icon, host and note. Click or Return opens the link. Copy Link and Remove work. One window test drives a link row.
10. ZenTerm finds gh from a Finder launch and reports missing, signed out or failed. The watcher polls every 2 minutes off the main thread and at once when a window comes forward. It parses every board state from recorded fixtures, with an injected clock.
11. The pull request shows under each root agent in its worktree and nowhere else. The card section shows checks, review and merge state, with Open PR, Copy Link and Open Check.
12. Checks Failed, Changes Requested, Pull Request Approved and Pull Request Merged fire once per head commit and check. One window test proves a toast's action reaches its handler.
13. `zen work pr <n>` attaches a pull request and persists the number. `zen wait --work pr:N` answers per the rules above, with `--until`.
14. A test run's outcome stays on the caller's record after its pane closes, and after a relaunch. A failing exit raises Test Run Failed.
15. `zen work progress` updates the latest run in place with counts, failure names and warnings. The card shows them.
16. A test proves the misidentification on today's code. After the fix, 9;4 from a run pane updates its work and never marks the pane an agent.
17. A build's outcome stays after its pane closes. Rows and the readout show running, progress, succeeded, failed and stopped. A failed build shows Build Failed in place of the completion card, and nothing stacks.
18. `--kind server` marks a run. `--output` works without `--wait` for a server. The port scan runs off the main thread and publishes on change. A test runs it against a real listener.
19. A server shows Starting until a port listens or the needle matches, then Ready with its primary port. The row, header and card show it, with Open, Copy URL and Show Pane.
20. An exited server keeps its row. Server Stopped fires on any exit ZenTerm did not cause, 0 included, never 130 or 143. A server leaves the generic completion card.
21. Stop, Open Output, Run Again and Restart show only while the parent agent lives. A rerun starts as the agent's child and replaces the same name.
22. After a relaunch, the port scan restores a running server's Ready state. A server that exited while ZenTerm was quit reports once.

## Related bug

Ctrl-Z in a `zen pane run` pane ends the job with exit 145 and closes the pane. This is filed separately in Polish & Bugs.

## Open items

- Confirm the `work.progress` flags.
- Check the no-dot rule for an all-finished pane in a dev build.
- The server board's untagged run row shows the globe icon. It should show the generic run icon.
