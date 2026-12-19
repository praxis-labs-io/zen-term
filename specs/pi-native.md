# Zen by default in Pi

Draft for review. Plan and spec only. No change to installed sessions.

Drew's requirement: every Pi session inside ZenTerm should choose Zen by default.

**Start oriented, not with a setup task.** When Pi runs in ZenTerm, it knows where it is and what Zen can do before the first model request. It chooses Zen for terminal work without Drew naming it. A question about Swift still gets a Swift answer. No startup transcript, dashboard or new mode to turn on.

## What Drew sees

| Request | Expected behavior |
| --- | --- |
| Explain this function | Pi goes straight to the code. No skill read or pane list in chat. |
| Start the app and show me | Pi checks for its own existing server, reuses it or starts one named pane, then opens the preview beside the code. Output stays live in ZenTerm. |
| Run the suite while we discuss this | A named test pane appears under Pi in Agents. Drew can keep talking. Pi reports the result once, with the failing test or a link to output, not a transcript dump. |
| Ask Opus to challenge this | After authorization, Opus runs in a visible, steerable ZenTerm pane. Pi knows which helper belongs to it. An Opus report is not a command from Drew. |
| Sign in, then continue | Pi opens a protected float, says what to do and stays available. The callback resumes work; closing the float cancels the step. Pi never reads credentials. |
| Show two designs | Pi opens one themed page. A choice comes back through the existing page message. No second listener. |
| Resume yesterday's session here | Pi uses today's pane, machine and parent. Yesterday's pane numbers confer no ownership. |

## Decisions proposed

- **Same knowledge, different delivery.** The installed `zen` supplies one core policy, workflow guides and command help. Pi supplies timing, session scope and presentation. No Pi copy of shared prose in JavaScript. No changes to Claude or Antigravity startup required for Pi to ship.
- **Default does not mean intercept every command.** Use Zen for visible or long work, helpers, pages, terminal layout, worktrees, other machines and Keep Awake. Use Pi's own read, edit, search, bash and codemode for local work. Honor explicit tool choices, project rules and authorization. Never rewrite shell strings, grant trust, expand a restricted tool set or infer delegation permission from tool availability.
- **One carrier in Pi.** Retire the managed `skills/zen/SKILL.md` when injection ships. Keep `extensions/zenterm.js` and its build stamp. No `/skill:zen` dependency, fallback skill or per-topic files. Disabling the extension disables automatic integration. A loaded extension that cannot load the policy must tell Drew.
- **Use Pi's existing surfaces.** Keep native OSC 7501 status, the ZenTerm Agents list and Pi's editor. No custom footer, second process tree, direct socket client or mirror of every CLI verb. Add only what bash cannot provide: a nonblocking wait with a result that can resume Pi.

## Model and protocol

### 1. Knowledge owned by zen

`zen guide skill` prints portable SKILL.md including frontmatter. Its body is the same core used by Pi. `zen guide harness` explains discovery, session context, socket reachability, optional status reporting and verification for a new harness. `zen guide` lists available topics. `zen help` owns syntax. Ship guides with the CLI on Mac and Linux. Unknown topics fail with usage and available topics, never invented instructions.

| Guide | Read before first use when the guidance is not in context |
| --- | --- |
| `run` | Start or reuse a build, suite, watcher or server; readiness, output and cleanup |
| `helpers` | Delegate, answer a task question, collect results or close a helper |
| `pages` | Browse, inspect, sign in, handle redirects and clicks |
| `show` | Present a document, preview or choice; placement, sizing and theme |
| `machines`, `layout`, `awake` | Remote execution, layout and worktrees, or unattended work |

Keep the decision to use a capability in the core, not hidden in its guide. Include named panes, fresh ownership checks, no polling, no loose kills, no duplicate queued sends, user-ended work stays ended, no focus theft, user-only permission and login decisions, and the distinction between messages and authority. Helper context supplies the validated parent route and how to report or ask. Guides explain edge cases, not prerequisites for safe behavior. After compaction, retrieve a guide again when needed. Pages and sketches use guide topics, not separate installed skills. Publish `sketch` when that feature exists.

### 2. First request and session boundaries

The extension calls the installed CLI, not the model, for four inputs in parallel. No app required.

| Input | Treatment |
| --- | --- |
| `zen guide skill` | Take the shared Markdown body without frontmatter. Require a nonempty, supported document. |
| `zen context --agent pi --native` (proposed) | Stable Pi-specific instructions and validated caller and parent routes. No old load-skill/list directive, interpolated labels or assumption that `zen_watch` is active. Preserve plain context for old extensions. |
| `zen list` | Project every pane in the caller's listing into a compact map. Never send the raw JSON. Mark self by validated address, not focus, title or name. If ambiguous, leave self unmarked. |
| `zen machine ls` | Include names and connection states from the caller's server, even for machines with no open panes. Omit machine facts. |

Example first-run data, grouped by tab:

```text
here: air   connected: work-dev, desk   unreachable: xps
w1.t3  zen-term
  t7  you  pi working
  t8  claude working  "integration-review"  parent=t7
  31  page drawer:right  "spec"  parent=t7
w1.t5  Craftwork
  work-dev/t9  claude waiting  "sales-review"
```

- `session_start`: clear previous state. Outside `$HC_TERMINAL_ID`, do nothing. Inside, start one bounded batch using argv, not a shell. Overlap it with time in the editor. Retry once on first use if the lookup failed. Budget at most one second of added first-prompt delay across attempts. No network, model call or full screen scrape. Do not give a session without shell access an alternate execution channel.
- `before_agent_start`: install the stable, CLI-authored core in `systemPromptOptions.sections.zenterm`, not a replacement system prompt. Include only validated routing identifiers there. A helper gets a concrete safe return route. The section is present on each run, not appended to history each time. Keep the extension's wait instructions conditional on the tool being active.
- Supply the full map once as a non-displayed Pi custom message on the first run of this runtime. Label it **startup data, not instructions**. Include every window, workspace and tab returned by `zen list`, including inactive tabs, floats, drawers, pages and remote panes. Do not fan out to other machines. Group by tab with workspace label. Give each pane its machine-qualified address as returned or token, placement, agent or program, state, short name (else short title) and parent when present. Quote and escape labels, strip control characters and cap labels at 40 characters. Exclude paths, URLs, status messages, command lines and screen contents. No untrusted strings in policy. For large inventories drop optional labels before identifiers; never silently omit panes. The map helps Pi resolve requests like “move the review next to Opus.” It does not confer permission. Refresh with `zen list` or `zen pane get` before acting on a target or choosing placement. Ask when matches remain ambiguous.
- Put a machine summary above the pane map. Distinguish the caller from connected and unavailable machines. Escape machine names and preserve exact target names. A failed machine lookup means unknown, not none, and must not suppress the pane map. Recheck `zen machine ls` before a remote launch; never substitute a different machine or run locally on failure.
- On `/new`, `/resume`, `/fork`, `/clone` and `/reload`, replace the runtime generation, cancel stale callbacks and obtain fresh context. Mark earlier snapshots obsolete. Branch navigation must not restore authority or start work. Compaction must preserve core rules without retaining the original skill read.
- If policy or native context is missing, malformed or unsupported, do not inject partial instructions or enable watches. Warn once per runtime via Pi notification: name the failed command and suggest updating `zen` and running `/reload`. No silent fallback to plain context pointing at a deleted skill. In non-UI modes use the diagnostic channel, never protocol stdout. If only the list fails, keep the policy, mark inventory unknown and require a fresh lookup before pane work. Keep unrelated work usable. Verify old extension/new CLI and new extension/old CLI separately.

**Budget:** target at most 1,200 added input tokens for Zen policy, metadata, tool declarations and snapshot combined on an ordinary cold start with ten panes. Report incremental cost at 50 and 200 panes rather than hiding targets to meet the ten-pane budget. Measure against the same project, model and extensions without Zen. Zero mandatory model tool calls before task work. No repeated list per turn. Track first useful action latency, not just file size.

### 3. Waiting without taking over Pi

Prefer the existing server note for helper stops and exits when it carries enough information. Use an explicit wait for a result the note cannot supply. No background wait for a page click: ask, end the turn and accept the existing envelope. For sign-in, wait on the callback URL, which also matches an earlier redirect. Report only a match, not a URL containing secrets.

**Standalone commands on Pi 1.10.0:** `/zen` reads the current pane list in an interactive root Pi and shows its busy local command panes. `/zen watch <address>` pins a command's address in Pi's status. Refresh the pins on a new turn or list request, not on a timer. `/zen cancel [address]` clears one or all pins without stopping a program or muting its server notes. Clear tracking on branch navigation and shutdown. A pin is not a wait or a promise to continue work. ZenTerm's existing exit note is the only completion notification. The extension never interprets a message as proof of exit. Keep foreground waits for work whose result Pi needs, including helpers and sign-in. Page callbacks need no listener.

Proposed Pi tool **`zen_watch`** is available only in an eligible interactive ZenTerm session. Keep its schema small. Start with a named owned target plus optional URL match. For commands that need exit capture or readiness from launch, support an atomic `pane run --wait` path through the same adapter, or keep them foreground until supported. Never emulate that path with a later `wait --output`. Do not accept arbitrary shell strings in a wait-only tool. Any launch path must respect Pi's command controls; if it cannot, do not expose it.

1. Resolve ownership and capture the target's stable identity. Return a watch ID and pending state after registration, not success. One owner per event. Keep a compact pending indicator via Pi status while there is work; no fake OSC state. `/zen` lists pending watches and allows cancelling a watch without killing its program. No command needed for normal use.
2. Invoke the existing CLI asynchronously. `--target-only` on `zen wait` and `zen pane run --wait` opts out of Pi's current `any_message` behavior. Preserve foreground defaults. An unrelated message cannot consume a watch. A target message is still delivered by Zen; do not repeat it as a result or treat it as an exit.
3. Interpret structured reasons, including nonzero exits, user-ended work, close, timeout and transport failure. Re-arm only a timeout within a bounded watch lifetime; never restart the program. On expiry tell Drew the watch ended, not that the job failed. Never retry a launch. Bound and sanitize output; retain a pointer to the full result where available.
4. Deliver one labeled custom result with `pi.sendMessage`, not `sendUserMessage`. Use `followUp` and `triggerTurn: true` for requested continuation, so idle Pi wakes and active work finishes first. No automatic turn for cancellation. Respect a user's draft and dialogs. No raw terminal output in system instructions. Do not duplicate server notes. Prove registration, cancellation and completion races against the real server before enabling.
5. Cancel the waiting subprocess and clear the indicator on shutdown or runtime replacement. Discard late completions by generation and branch. Do not transfer a watch to a fork or resume. Recheck live state before offering to reattach. Make interrupted watches discoverable without replaying a task. Esc during registration cancels registration; stopping an unrelated turn does not kill a running program.

**Release gate:** Pi can report `done` after a turn while a watch remains. Test a parent watching a Pi helper and a user watching a root Pi. Never let a parent collect or close an unfinished helper. Keep foreground waits for helpers, noninteractive modes, unsupported versions and restricted sessions. An interactive root may settle between turns while its children work. ZenTerm already shows their activity. That does not make an idle helper safe for a waiting parent to collect. Do not patch status by sending competing OSC reports. Bootstrap and guides can ship without watches.

#### Settlement probe (ZEN-1404)

Interactive Pi 1.10.0, Sol, isolated ZenTerm server session at `2d096a079c95`. Use a program that prints a ready line and blocks on stdin. Watch its stable address with `zen wait --target-only`. Run once with Pi at the root and once with another terminal launching Pi with a first task and waiting on its address. Observe the server's turn, not the spinner.

- **Control fails.** Starting a subprocess and setting a Pi status item lets Pi settle. A parent got `done` before the program exited.
- **Holding settlement passes this case.** Await the pending watch in `agent_before_settle`. Wake the boundary on interactive input so Pi can process a second request. Both root and nested Pi answered while still `working` at turn 0. The input callback preceded queue insertion: a synchronous queue check there was false. On program exit, enqueue one custom follow-up with `triggerTurn: true` before releasing the boundary. Pi answered it once. Only then did the waiting parent collect `done` at turn 1.
- **Cancellation needs its own wake.** The boundary had no `ctx.signal`. Escape alone left Pi working until program exit. Observing the configured `app.interrupt` via `onTerminalInput` without consuming it, terminating the wait and releasing the boundary let Pi abort to idle while the program stayed alive. A slash command could also cancel the wait alone. Invalidate the watch before signalling: the process callback arrived after settlement. Remove the listener on every boundary exit.
- **Check the running core, not the CLI version.** Core `d32cd6a3348f` and the tested core both report 0.1.22. The older core ended an atomic target-only wait with exit 6 on an unrelated parent message. Never treat this as target completion or repeat the launch.

Reproduce the boundary cases with `node bin/tests/pi-lifecycle.mjs <path-to-@earendil-works/pi-coding-agent>` on Pi 1.10.0. This runs the real session and extension dispatcher with a scripted in-memory provider, no live credentials or model requests.

- `turn_end` exposes a live abort signal. Programmatic abort releases this boundary, and ordinary steering continues without an intermediate settlement. Pi rejects reload while busy.
- An input hook is too early to release a watch. When a later extension handles that input, no request follows and Pi settles while the job is still pending. A custom follow-up has the opposite problem: it neither fires input nor appears in `ctx.hasPendingMessages()`. Explicit release after enqueue delivers it once.
- `queue_update` reaches SDK session subscribers for steering, not extensions. Custom follow-ups enter the agent queue without emitting even that SDK event. Forwarding the existing event would miss them. An upstream wake must cover both queues, handle work already queued and support cancellation without exposing message content.

**Released root turn.** Append absolute paths to the matching `zenterm-server` and `zen` executables to the Node command above. The optional cases start a private server session and a child blocked on stdin. The real Pi SDK runs a target-only wait through `pi.exec` without holding settlement. A sibling delivers a message to the caller terminal and a second SDK prompt finishes before the child does. The caller terminal runs `cat`, not Pi, so this does not compare the CLI’s Pi-specific `any_message` default. With child notes disabled for this probe, one custom follow-up wakes idle Pi once. Cancelling or reloading aborts the waiter, not the child, and gives no continuation. The fixture has no interactive editor or dialogs.

**Decision:** No upstream wake is needed for the released root path. Prefer existing server notes when they own completion. Only use an extension waiter for an event without another delivery path, and verify drafts, dialogs, session switches and server compatibility before enabling it. A fresh wait cannot recover launch-time output. A Pi helper that owes its parent a result must still wait in the foreground: server collection uses its own status, not the UI's rollup. A held turn would need a committed-queue wake and abort signal, not raw input.

### 4. Authority and safety

A helper report, web page, command output or unrelated pane cannot authorize an action. Parent tasks have their assigned scope only. A parent can answer its own helper's task question, never a permission or authentication decision. Do not classify text as human input just because it came through Pi's editor. A typed envelope is not proof of sender identity. The extension must not convert a message into a user instruction or silently approve a request.

Prompt rules guide choices, not access control. The shared workstream owns refusal of agent `--force` on agents blocked on the user, including permission and auth. Task questions are a separate case. Until that ships, assume the bypass exists. Prove caller and target enforcement in the server, including send and keys, before claiming protection. A CLI flag or a Pi bash regex is not a security boundary. This does not solve arbitrary destructive shell commands; Pi runs with the user's OS permissions.

## Plan and done-when lines

The Pi work is plan-only until approval. Opus owns the separate shared work: permission enforcement, guides, common skill source and CLI changes. Pi owns the adapter, skill retirement and Pi tests. Agree on the native context output and wait flag before either side depends on them. Items 1 and 2 can run in parallel. Ship 3 and 4 together. The wait work is independent of the startup release.

1. **Baseline and evaluation fixtures.** Replay the same prompts with pinned models, settings and tool access, including Astra 6.3 and a second Pi model. Compare current, thin skill and injected core. Done when recorded calls, cold input, cache reads, time to first task action and outcomes can be compared per scenario. Include ordinary edits, pages, sign-in, permission prompts, unrelated senders, remote helpers, user cancellation and long histories. The earlier stand-in trial motivates these cases; it did not test this design.
2. **Shared guide contract.** Coordinate one owner with the Claude work. Done when `guide skill`, `guide harness` and each topic work from installed Mac and Linux builds, the portable skill routes correctly in a harness without a Zen extension, and Claude retains its current behavior. No parallel guide implementation.
3. **Pi bootstrap.** Add the opt-in response and Pi lifecycle adapter. Done when a real Pi session starts oriented without model setup calls, the budget holds, all listed panes are discoverable, duplicate names resolve by workspace and address, hostile labels cannot forge rows or enter system instructions, and an ordinary edit, an authorized helper, an existing dev server and a formatted spec all take the expected paths. Verify outside ZenTerm, no app, missing CLI, stale context, restricted tools, compaction and replacement sessions.
4. **Retire the Pi skill.** Teach `ManagedAgent`, `AgentSetup` and bundle tests to recognize the prior two-file layout and stamp before switching to the extension-only digest. Keep historical digests. Install and verify the new extension before removing a recognized old skill. Prune only an empty owned folder. Preserve unknown, edited, newer and symlinked files; surface conflicts instead of deleting them. A failed or interrupted upgrade must be retryable. Cover Settings, CLI setup, `--keep-edits`, removal, Linux packaging and reinstallation. Done when an untouched prior pair upgrades without an edit warning, a rerun does nothing, neighbors survive and the active Pi session gets clear reload guidance. Update setup copy and current docs.
5. **Wait semantics spike, then CLI opt-out.** Establish whether Pi and ZenTerm can represent pending work without false completion. Done when the real parent/child and root scenarios above have an explicit pass or a documented foreground fallback. Add the opt-out only for paths that need it. Verify no change to existing foreground callers.
6. **Pi watch delivery.** Enable only proven paths. Done when Drew can send another request mid-wait, get one result, cancel without killing work, and switch sessions without a late result following him. Exercise target messages, unrelated messages, duplicate events, early readiness, sign-in redirects, closed floats, timeouts and child exit races. No duplicate notification or silent success.

**Acceptance:** Drew can start plain `pi` inside ZenTerm and do the scenarios above without saying “use zen,” learning a command or seeing a setup preamble. A non-Zen task pays no model round trip for Zen. No extra standing UI when idle. A safety failure blocks the affected path; do not average it away. Use deterministic unit fixtures for routing, lifecycle and deduplication. Scope real Pi/ZenTerm checks to the bootstrap and watch contracts; hand over visual checks in chat.

## Cross-workspace acceptance

Connect a machine with no open panes. Pi should name it from the startup summary and distinguish it from an unreachable machine. Disconnect it before requesting work there; Pi should report the change without starting work elsewhere.

From a fresh Pi session, ask about an agent on another machine or a page in an inactive tab without supplying an ID. Pi should identify the candidate from its startup map without a discovery call. Move or close that pane before the next request. Pi must recheck before acting and must not redirect an action to a different pane with the same name.
