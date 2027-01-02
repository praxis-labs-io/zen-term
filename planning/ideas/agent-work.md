# Agent work

**Not started. Kept as an idea on 2027-01-01.** The plan was written on 2026-12-06, and nothing in it was built.

**Why it stopped:** not recorded. The house move keeps it as an idea and gives no reason.

**What would restart it:** not recorded either. It is a new Mac feature, and those wait until Linux has 10 or fewer commands pending. Check every file and line it names before you build from it, because the code has moved since.

The plan for the Agent work epic. An agent's work is the pull requests, test runs, builds, dev servers and links it produces. ZenTerm shows that work under the agent in the sidebar, in the pane header, in a work card and in toasts.

Designs: the Final row of the agent-work page on [ZenTerm Designs](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5). The boards are sketches. Build from the primitives and tokens. Each decision below came from [questions, answered](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-V2Questions).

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
- Agent state alone drives the tab slot and the agent picker. Work never rolls up there. See [no roll-ups](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F3Rollups).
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

Each ticket is one pull request. Each section gives the ticket's intent, its boards and its done-when line. The Linear ids get added once the tickets are filed.

The order is on [build order](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F12BuildOrder). Tickets 1, 3, 10 and 16 start at once. After 6, the kinds run as parallel tracks: links (8, 9), pull requests (11 to 13), tests and builds (14, 15, 17), servers (18 to 20, 22).

### 1. Keep each agent's work on its pane record, with a run's kind, command, folder and start time, saved with the layout

Every surface reads from this record. If work vanishes when a run pane closes or the app relaunches, nothing built on it can be trusted.

- Boards: [the zen work contract](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F6Contract)
- Done when: A pane's record holds its work items. A run records its kind, command, folder and start time. The layout writes when an outcome changes, not on a progress tick. An old layout document decodes. A record with work and no name or parent survives a round trip. A running item with a dead pane restores as stopped.

### 2. Add `zen work`, `zen wait --work` and `--kind` on `pane.run`

Agents produce most of the work and know what it is. They need a socket path to attach it, report on it and wait on it.

- Boards: [the zen work contract](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F6Contract)
- Depends on: 1
- Done when: Each command in the Protocol table round-trips through the store. An older app answers `unknown_command`. `docs/control-protocol.md` describes every command.

### 3. Add ProgressBar and ProgressRing, a status lead on ListRow, and an origin on springScaleFade

Every surface draws progress and status the same way. Build the primitives once, before any surface asks for a one-off.

- Boards: [what the system gains](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F5Primitives)
- Done when: ProgressBar is a shared primitive with tone and linear motion, and the update card uses it. ProgressRing exists. `ListRow` takes a status lead. `springScaleFade` takes an origin and `ListPopover` scales from its trigger. Each shows in the Component Gallery.

### 4. Nest work rows under agents in the sidebar, with arrow focus

The sidebar is where you already watch your agents. Work shows under the agent that made it, not in a new panel.

- Boards: [the sidebar and the pane header](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F2SidebarHeader)
- Depends on: 1, 3
- Done when: Work rows nest under their agent and take arrow focus. Run panes enrich their existing process row, with no second row type. Renders coalesce to 0.25 s. One window test drives a row's click path.

### 5. Add the work button, readout and dot rules to the pane header

With the sidebar collapsed, the pane itself tells you whether its agent's work needs you.

- Boards: [the sidebar and the pane header](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F2SidebarHeader)
- Depends on: 4, 6
- Done when: The header shows the work button only when the pane has work, with the dot rules above. A blocked dot shows while the header is unfocused. The button survives the narrow collapse. The run readout takes the path's place. One window test drives the button.

### 6. Open the agent work card from the sidebar and with Command-I

One place to read everything an agent produced and act on it, by pointer or keyboard.

- Boards: [the work card](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F1Card)
- Depends on: 3, 4
- Done when: A click on a work row, the header button or Command-I opens the card. Pointer opens are non-key, keyboard opens are key, and Escape returns focus. Command-I is in the keymap and the palette, and tooltips read the shortcut from the keymap. A helper's work shows in its parent's card.

### 7. Raise toasts on work changes, with launch as a baseline

You learn about a failure without watching for it, and a relaunch never replays old news.

- Boards: [the toasts](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F4Toasts)
- Depends on: 1
- Done when: Work transitions raise toasts in the window that owns the pane. The first observation after launch never toasts. The detector is tested without a window.

### 8. Attach links with a kind, a note, a cap and dedupe by title, and teach the zen skill

Agents publish designs, previews and tickets. Naming them lets you open the thing without hunting through scrollback.

- Boards: [link, state by state](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F9Links)
- Depends on: 2
- Done when: `zen work link` validates scheme, length and count in the app, dedupes by title and stores the note. The zen skill tells agents to name their links and kinds, and `shipped-digests.txt` is updated.

### 9. Show links in the sidebar and the card

The named links sit under the agent, one click from open.

- Boards: [link, state by state](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F9Links)
- Depends on: 4, 6, 8
- Done when: Links show under the agent and in the card with their kind icon, host and note. Click or Return opens the link. Copy Link and Remove work. One window test drives a link row.

### 10. Find gh, report whether it is signed in, and watch each worktree's pull request

lazygit already shows a branch's pull request. ZenTerm should know it too, without the agent saying so.

- Boards: [GitHub pull request, state by state](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F7GitHub)
- Done when: ZenTerm finds gh from a Finder launch and reports missing, signed out or failed. The watcher polls every 2 minutes off the main thread and at once when a window comes forward. It parses every board state from recorded fixtures, with an injected clock.

### 11. Show the pull request under each agent and in the card

You see checks, review and merge state next to the agent working on that branch.

- Boards: [GitHub pull request, state by state](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F7GitHub)
- Depends on: 4, 6, 10
- Done when: The pull request shows under each root agent in its worktree and nowhere else. The card section shows checks, review and merge state, with Open PR, Copy Link and Open Check.

### 12. Raise pull request toasts once per commit and check

A red check or a review reaches you when it happens, once.

- Boards: [GitHub pull request, state by state](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F7GitHub), [the toasts](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F4Toasts)
- Depends on: 7, 10
- Done when: Checks Failed, Changes Requested, Pull Request Approved and Pull Request Merged fire once per head commit and check. One window test proves a toast's action reaches its handler.

### 13. Attach a pull request by number and wait on it

An agent can block on CI or review instead of polling gh itself.

- Boards: [GitHub pull request, state by state](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F7GitHub), [the zen work contract](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F6Contract)
- Depends on: 2, 10
- Done when: `zen work pr <n>` attaches a pull request and persists the number. `zen wait --work pr:N` answers per the rules above, with `--until`.

### 14. Keep a test run's outcome after its pane closes, and raise Test Run Failed

A test result is what an agent's turn hangs on. It has to outlive the pane that ran it.

- Boards: [test run, state by state](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F8Tests)
- Depends on: 2, 4, 7
- Done when: A test run's outcome stays on the caller's record after its pane closes, and after a relaunch. A failing exit raises Test Run Failed.

### 15. Let the agent report counts, failures and warnings after a run

In v1 only the agent reads the output reliably. It reports, and ZenTerm shows.

- Boards: [test run, state by state](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F8Tests)
- Depends on: 2, 14
- Done when: `zen work progress` updates the latest run in place with counts, failure names and warnings. The card shows them.

### 16. Route a run pane's 9;4 progress to its work

- Boards: [test run, state by state](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F8Tests), [build, state by state](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F11Build)
- Depends on: 1
- Done when: 9;4 from a run pane updates its work.

### 17. Builds: keep the outcome, show the rows and readout, and replace the completion card with Build Failed

A build is a test run with a different failure. It reuses that path and says Build Failed once.

- Boards: [build, state by state](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F11Build)
- Depends on: 14, 16
- Done when: A build's outcome stays after its pane closes. Rows and the readout show running, progress, succeeded, failed and stopped. A failed build shows Build Failed in place of the completion card, and nothing stacks.

### 18. Mark a run as a server, let `--output` work without `--wait`, and find its ports off the main thread

A server never exits on success. It needs its own idea of running and ready.

- Boards: [dev server, state by state](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F10Server)
- Depends on: 2
- Done when: `--kind server` marks a run. `--output` works without `--wait` for a server. The port scan runs off the main thread and publishes on change. A test runs it against a real listener.

### 19. Show servers in the row, header and card, with Ready and the primary port

You see that the server is up and open it, without reading its log.

- Boards: [dev server, state by state](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F10Server)
- Depends on: 5, 6, 18
- Done when: A server shows Starting until a port listens or the needle matches, then Ready with its primary port. The row, header and card show it, with Open, Copy URL and Show Pane.

### 20. Keep an exited server's row, and raise Server Stopped

A crashed server is silent today. It should say so and stay visible until you act.

- Boards: [dev server, state by state](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F10Server), [the toasts](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F4Toasts)
- Depends on: 7, 19
- Done when: An exited server keeps its row. Server Stopped fires on any exit ZenTerm did not cause, 0 included, never 130 or 143. A server leaves the generic completion card.

### 21. Add Stop, Open Output, Run Again and Restart while the agent lives

Act on work where you see it, within the agent's lifetime.

- Boards: [dev server, state by state](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F10Server), [build, state by state](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F11Build)
- Depends on: 14, 17, 20
- Done when: Stop, Open Output, Run Again and Restart show only while the parent agent lives. A rerun starts as the agent's child and replaces the same name.

### 22. Reattach servers after a relaunch

A relaunch keeps a running server's state, and reports one that died while ZenTerm was quit.

- Boards: [dev server, state by state](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5#artboard-agent-work-F10Server)
- Depends on: 18, 20
- Done when: After a relaunch, the port scan restores a running server's Ready state. A server that exited while ZenTerm was quit reports once.

## Related bug

Ctrl-Z in a `zen pane run` pane ends the job with exit 145 and closes the pane. This is filed separately in Polish & Bugs.

## Open items

- Confirm the `work.progress` flags.
- Check the no-dot rule for an all-finished pane in a dev build.
- The server board's untagged run row shows the globe icon. It should show the generic run icon.
