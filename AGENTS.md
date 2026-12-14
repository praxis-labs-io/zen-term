# zen-term: project rules

Native macOS terminal. Swift + SwiftPM + AppKit over
libghostty (the sole backend, embedded as `GhosttyKit`).

## The docs

**Everything in `docs/` describes what is true today.** If a change makes a doc
wrong, the change fixes it. Docs never describe cancelled features, speculative work,
or how something used to be.

| File                              | Holds                                                              |
| --------------------------------- | ------------------------------------------------------------------ |
| `docs/architecture.md`            | how the app fits together, and the constraints that shape it       |
| `docs/swift-conventions.md`       | AppKit and Swift traps past what a linter catches                  |
| `docs/design-system.md`           | the chrome's tokens and the rules for using them                   |
| `docs/releasing.md`               | `bin/release`, versioning guards, notarization, Sparkle            |
| `docs/third-party-notices.md`     | re-probing the notices after a ghostty pin move                    |
| `docs/control-protocol.md`        | the control socket wire contract `zen` speaks                      |
| `docs/nvim-navigator-protocol.md` | the nav socket wire contract                                       |
| `docs/nvim-theme-protocol.md`     | the published theme contract                                       |
| `docs/config/*`                   | the reference config files users open                              |
| `docs/release-notes/*`            | one curated file per version                                       |
| `docs/CONTRIBUTING.md`            | what an outside contributor reads: setup, the gate, the boundaries |

**Internal docs accumulate stale detail, so they hold only what is load-bearing now.**
No history, rejected designs, measurements, ticket ids, UI copy reasoning, or anything
already in `docs/config` or this file. The why of a change goes in the commit or pull
request. A change that adds to one of these docs rereads it for something stale first: a
line that stopped being true, or that now lives in `docs/config` or this file. Cut that.
Never delete a true, load-bearing line to buy room for another one. User-facing guides
live on the website, not in `docs/`.

## Specs

**An epic's spec lives in `specs/<epic>.md`, committed, while the epic is in flight.**
It holds the decisions, the model, the protocol and the tickets with their done-when
lines, and the tickets are written from it. A ticket's pull request updates the spec
when the code departs from it. When the epic ships: fold anything architectural into
`docs/architecture.md`, then delete the spec. It is not a doc and never goes in
`docs/`, and it never goes in Linear. **Linear holds the work to be done**: each
ticket names its change and its done-when lines, and points to the spec for the why.

## Build / run / test

Terminal-native. Xcode must be installed for the toolchain, but you never open it
(`open Package.swift` only for a debugger or Instruments session).

- `bin/build-ghosttykit` once per machine, and again whenever the ghostty pin, a
  `patches/ghostty-*.patch`, `bin/lib/ghostty-patches.sh`, or the script changes. `bin/run`, `bin/check` and
  `bin/release` refuse a GhosttyKit built from other inputs (`bin/build-stamp`).
- `bin/build-zenterm-server` once per machine, and again whenever the zen-server pin,
  the ghostty pin, `mise.toml`, a `patches/ghostty-*.patch`, `bin/lib/ghostty-patches.sh`,
  `bin/build-ghosttykit`, or the script changes. Needs `mise` and a current GhosttyKit.
  It builds the Mac server and the Linux payloads. The same three scripts refuse a
  missing server or payload, or one built from other inputs.
- `bin/run` (build and launch, filters linker noise) / `swift build` / `swift test`
- `bin/check` is **the macOS gate** (mirrors the macOS CI jobs): `bin/lint`, then build and
  test. Between those two, `bin/check-warnings` fails on any compiler warning from
  `Sources` or `Tests`, because `.treatAllWarnings` leaves an isolation warning in a
  Swift 5 target a warning. CI runs its tests through `bin/ci-test`, which runs the same
  check, samples a test still running past the time limit, samples and stops a test
  that prints nothing for 3 minutes, records the machine's busiest processes beside
  each of those samples, and names the test a crashed test process was running,
  copying its crash report into the test-log artifact. `Unit Tests` and
  `Integration Tests` run on separate macOS runners. Each runner builds and
  runs its tests serially.
  `bin/ci-test --unit` excludes `IntegrationTests`. `bin/ci-test --integration`
  runs only `IntegrationTests`. CI turns off XCTest's in-process
  symbolication (`XCTDisableAggressiveSymbolication`), so a thrown error there reports `<unknown>:0`. `bin/lint` is the only place the lint commands live: `swift format lint
  --strict` and `swiftlint --strict` (the version `mise.lint.toml` pins) over `Sources`
  and `Tests`, or the files named. `bin/lint --fix` auto-applies fixes. The
  pre-commit hook in `.githooks` runs it on staged Swift files. Every SwiftLint rule is an
  error, and its message says why. `.swiftlint/baseline/<rule>.json` holds the violations
  older than its rule, and nothing adds an entry: fix a new violation, or disable it at its
  line with a one-line why. An entry the tree no longer violates fails too
  (`bin/lint --prune <rule>`), and `bin/lint --move <old> <new>` keeps a moved file's
  entries. A whole-tree run greps `docs/` and `README.md` for the copy rules. After the
  tests, `bin/check-test-times` fails any test that ran
  past its limit, in `bin/check` and `bin/ci-test`. `bin/slow-tests.txt` holds the tests older than
  the limit, and nothing adds one: make the test faster. `bin/check` and
  `bin/ci-test` run tests with `--no-parallel`. A whole-tree run also
  fails a branch that makes a type listed in `bin/oversized-types.txt` longer than on its
  merge base with `origin/main`: move code out of the type first. It also fails a listed
  type that has dropped to the file's threshold: delete its line. `bin/check` and CI run
  tests with `SWIFT_TESTING_XCTEST_INTEROP_MODE=complete`, so an XCTest assertion fails a
  Swift Testing test. Xcode 27.0 is the reference toolchain, the one CI selects.
- The Linux zen CI job uses `bin/linux-zen compile` to build static aarch64 and
  x86_64 binaries. It builds on pushes to main and on ready pull requests that
  change Linux build inputs or a target in `zen`'s dependency graph in `Package.swift`.
- **Stop a dev build by its exact binary, never by a loose pattern.** Use
  `zt-drive.sh quit` (the `drive-dev-app` skill), or `pgrep -f '\.build/.*/ZenTerm$'`
  and check it matched one process. `Products/Debug/ZenTerm` also matches
  `ZenTermTests.xctest`, so a loose `kill` silently kills a test run in progress in any
  worktree. `.claude/hooks/refuse-loose-bash.py` refuses that kill, and `git commit
  --no-verify`, in an agent's Bash call.
- **An agent's Swift build passes `--jobs "${SWIFT_BUILD_JOBS:-4}"`.** SwiftPM starts
  one compiler per core by default, and several agents build on one Mac at once. The
  hook refuses `swift build`, `test` or `run` without `--jobs`. `bin/run` and
  `bin/red-proof` pass it themselves; `bin/check` and CI do not.

### What to test, and what to show

**Test what can be silently dead. Show the rest.** A test earns its keep where a
thing can be broken while looking fine. Anything you would catch by glancing at the
screen goes in the runbook.

- **One window test per wiring path. Everything else runs without a window.** A
  control, chord, menu item or gesture gets one test that drives the real control in
  a real window with a real event, proving the event reaches its action. A test that
  only checks the backing view model passes while the control is dead, so this test
  is not optional. Every other case, such as which tab opens, where a pane lands or
  what a command does, tests the logic below the control directly. Reaching logic
  through a window because it is the easy path is the bug this rule exists to stop.
- **Older window tests break that rule, and they move when something warrants it.**
  A change to code they cover moves their logic below the window in the same PR,
  keeping the one wiring test. A window test that fails CI gets its whole suite moved
  in a PR of its own, taken from Linear's "On demand: window tests" milestone. Its
  flake is tracked like any other. Never move a suite nothing warrants.
- **The event has to be real too.** AppKit puts `.function` and `.numericPad` on
  every arrow `keyDown`, so a synthesized `modifierFlags: .option` is a keystroke
  macOS never sends. Match modifiers against the reservable set (`[.command,
.shift, .option, .control]`).
- **Prove a new test can fail.** Reinstate the bug and watch it go red. A test
  written against working code can assert the wrong thing and pass for the wrong
  reason. `bin/red-proof <filter> [paths]` reverts the fix to the merge base, builds,
  fails unless the filter fails, and restores.
- **Every Swift Testing suite is declared `@Suite(.leakChecked)`.** The trait fails a
  test that leaves a surface or a child process behind, and `bin/lint` fails a suite
  without it.
- **Layout, placement, motion, color, hover state and tooltips are the runbook's,
  not a test's.** One exception is a budget the eye cannot check: copy against a
  fixed wrap column (`ToastView.messageFont` / `messageMaxWidth`) wraps mid-phrase
  invisibly, so measure that. A tooltip's text that names a shortcut read from the
  keymap is tested too, because a hardcoded shortcut only shows after a rebind. Read
  the text directly, never by hovering.

**No test waits on real time or runs past the limit in `bin/check-test-times`.**

The failures behind each of these are in `docs/swift-conventions.md`.

**A runbook is handed over in chat, never written to disk** (the `runbook` and
`interactive-runbook` skills). A new chord always gets a line, because a keyboard
path crosses `KeyInterceptor`'s event monitor _before_ the responder chain and no
view-level test covers that.

## Architecture: the seam (load-bearing)

- `Sources/TerminalKit/` owns the seam (`TerminalSurface` protocol + types) and the
  libghostty backend. It is the **only** target that depends on `GhosttyKit`.
- `Sources/ZenTerm/` is the chrome. It depends on no backend (`TerminalKit`, `PaneKit`,
  `TabKit`, `LayoutKit`, `WorktreeKit`, `AppLog`, Sparkle, and `ServerKit` for its launch types and a server's names) and must never `import GhosttyKit`. `TerminalKit` imports it with `internal import`, so no
  public `TerminalKit` API can expose a ghostty type. The package graph does not stop another
  target from importing it; the `ghostty_below_seam` lint rule does. `ghostty_names_above_seam`
  keeps libghostty's `GHOSTTY_` and `ghostty_` names out of the chrome too.
- Anything only one backend can do stays **below** the seam. The protocol grows only
  to hold what the chrome needs from _any_ terminal.

## Swift conventions

- One primary type per file.
- Public API in `TerminalKit` is `public`. Prefer `struct` / `final class` / `type`.
- **Never block the main thread.** No synchronous subprocess, filesystem walk, or
  blocking I/O on the main queue. The chrome _is_ the product,
  and a stalled main thread is a beachball. Work off-main, hop back to main
  for the UI update.
- **Comments follow the global comment rules.** Contract docs go only on `public` API
  in `TerminalKit`, `ServerKit`, `PaneKit`, `TabKit`, `LayoutKit`, `WorktreeKit`, `Digests` and `AppLog`, never in `ZenTerm`
  (an app target) and never in tests.

- **Read `docs/swift-conventions.md` before touching window sizing, event routing,
  layers, config live-apply, or interaction tests.** Add to it when a new trap bites.

## Copy (load-bearing)

**These rules govern any word a person outside the project reads:** in-app copy
(toasts, empty states, button labels, Settings captions, errors), `docs/config/*`, the
README, and release notes (curated for the person downloading, not a git log).

- **`bin/lint` rejects an em dash, a hype word and "Are you sure?"** in a Swift string, `docs/`
  and the README, and a modifier glyph before a key in a chrome string. Titles take a colon.
- **No adverbs.**
- **One word per concept** (pane not split, workspace not project/repo, shortcut not
  keybind, copy not carry).
- Confirmations state the consequence.
- **Casing follows the macOS split.** Title Case: buttons, window, modal and toast
  titles, section headings, menu, dropdown and segment items, palette commands, hint
  labels, state words (Not Connected, Needs Login). Sentence case: messages, field captions, tooltips, placeholders, empty states.
  A name keeps its own casing (zen, Keep Awake).
- **Cancel backs out of a choice** (forms, confirms, pickers). **Dismiss clears
  something informational** (toasts). A button that names its action says the action.
- **No hardcoded rebindable shortcut in copy.** Read it from the keymap
  (`CommandCatalog.spec(for:).shortcut`).

## Design system

**`docs/design-system.md` is the chrome's design system:** color roles, ink, fills,
accent, state, type, space and shape, elevation, motion. Read it before any UI change.
Two rules never bend: the chrome never hardcodes a color (everything resolves from
`Theme.current`, or it ignores a bring-your-own theme and washes out on a light one), and
never a literal font, size, radius, shadow or duration (each comes from a token).
`bin/lint` rejects the spellings of both that a regex can see.

## Designs

**Every ZenTerm design lives on one canvas: [ZenTerm Designs](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5).**
New designs go on that canvas, never a separate artifact. It has one page
per feature: new artboards go on the feature's page, in a titled section, and a new
feature gets a new page. Pages are ephemeral, so none is named here. Read
`project/canvas.json` first and keep what is already there.

**A board is a sketch, never the source of truth.** It communicates an idea. The
component library (the primitives, shown in the dev build's Component Gallery) and the
chrome tokens are the truth. Build from them: map a board onto existing tokens and
primitives, never copy a value off it, and flag where a board asks for something the
system does not have.

## Linear: ZenTerm workspace

The Linear MCP (`linear-zen-term`) is connected to the **ZenTerm** workspace. Every
issue lives on the single **ZenTerm** team (key `ZEN`). Status ladder: Backlog, Todo,
In Progress, In Review, Done.

- **Address statuses and projects by name, never a UUID.** `save_issue` takes
  `state: "In Review"` and `project: "Polish & Bugs"` directly. Hardcoded ids are
  banned: a workspace move invalidates them, and names survive it.
- **A project name that "matches more than one project" needs its id for that one
  call.** The four durable project names exist on every team in the workspace (ZEN,
  ZNN, ZNR, ZNO, ZNL), and `save_issue` does not scope the project lookup by the
  `team` you passed alongside it. Resolve it with `list_projects`, then confirm which
  row is ours by listing its issues and checking the identifier prefix is `ZEN-`;
  the order `list_projects` returns is not the answer. Pass that id for the call and
  do not write it down anywhere: it is exactly the kind of id the rule above bans,
  and the next workspace move invalidates it. Statuses and the uniquely-named epic
  projects still resolve by name.
- **Branch names come from the ticket's `gitBranchName` field, verbatim.** Do not
  abbreviate the slug, and do not add or drop a prefix. Reference the issue id in
  commits and PRs so Linear auto-links.
- **A PR that resolves a GitHub issue says `Closes #N` in its body.** A `ZEN-`
  reference never closes a GitHub issue. Before opening a PR, check
  `gh issue list` for one it resolves.
- Every ticket needs a project, a priority, a label, and a status. No orphans. The
  four durable projects are by kind of work: **Polish & Bugs** (rough edge while
  using it), **Feature Backlog** (want a new capability), **Performance and
  Code-Quality** (no user sees a difference), **Release & Distribution** (shipping a
  build). Labels slice across them. CI flakes go in **CI**, as "How a PR gets to
  main" says.

### Epics

- **An epic IS a Linear Project, never an issue.** Task tickets belong directly to
  the project. There is no "epic tracking issue".
- **A ticket is PR-sized: 1 ticket = 1 branch = 1 PR.** Size to the pull request,
  not to plan tasks. A PR-sized ticket usually bundles several plan steps into one
  independently reviewable, independently mergeable change. The exception is a
  tightly-coupled foundational stack where nothing is separately mergeable; when
  that happens, still create a ticket per task afterward so each keeps its history.

## Contributors

The repo is public and MIT (`LICENSE`, `Copyright (c) 2026 Praxis Labs`).
`docs/CONTRIBUTING.md` is what an outside contributor reads: it is a subset of this
file plus the things only they need. **Keep the two agreeing.** Where they overlap,
this file is the authority; where they disagree, one of them is a bug.

Linear is private, so a `ZEN-` reference is maintainer bookkeeping. Never write copy
or a doc that asks a contributor to look at a ticket, and never gate a contribution
on one existing. An outside pull request gets a ticket created for it, not the other
way round.

## Shipping

The **`ship-feature` skill** owns the PR flow (local gate, `/code-review`, triage,
PR ready for review). Cutting a public release is the
**`release` skill**, over `docs/releasing.md`.

**Neither runs on its own.** A feature looking finished is not the trigger; Drew
asking to ship it is. Say the work is ready and stop there.

Two things that flow does not decide for you:

- **Triage leaves no tech debt.** Fix, mitigate, or ignore every finding, in this
  PR. Suggest a Linear ticket only for a complex or risky finding, and file it only
  when Drew agrees. Never leave an in-code `TODO`.
- **Status:** you drive Backlog to Todo to In Progress. The GitHub integration moves
  In Review and Done on its own once a PR is ready or merged, so do not set those by
  hand.

For a docs-only change (`AGENTS.md`, `docs/`, `specs/`, a skill) or a genuinely
trivial tweak (a one-line constant), skip the ceremony entirely and commit straight
to main.

### How a PR gets to main

The "CI must pass" ruleset uses the `Unit Tests`, `Integration Tests`, and `Lint` checks and accepts
branches behind main. Pull requests
that change only docs, specs, or skills satisfy both test checks with skip steps
on Ubuntu. Changes under `docs/config/` run the macOS builds and tests because
`ReferenceConfigTests` reads those files. These override ship-feature and the
global rules for this repo:

- **CI is the gate. Agents never run `bin/check`.** Before a push, run `bin/lint` and
  the suites the change covers, then push and let CI run the rest. `bin/check` is for
  Drew and `bin/release`.
- **Review before the first push.** Run `codex review --base origin/main` beside the
  headless `/code-review`, triage both in one table, fix, then run codex once more on
  the fix. Push once. No review pass starts after the PR opens.
- **Wait with `bin/wait-ci`** from the branch's worktree, right after the push. It
  waits until the PR's head is your `HEAD`, then on its required checks, and exits 2 at
  once on a conflict, which starts no CI. `bin/wait-ci <pr> <sha>` names both.
- **Merge main into a PR only when GitHub reports a conflict.**
- **Two reruns at most.** A failed CI run may be rerun twice. Name each failing test
  and its failing line in the report, even when a rerun passes.
- **Every flake is tracked in Linear's CI project.** A flake is a test that fails on
  code its PR does not touch. The parent records each one from the helper's report:
  a ticket for a test that has none, else a comment on its ticket, naming the PR,
  the run and the failing line. A test that fails a third time on one PR goes to the
  parent with that line, and the PR skips it with `.disabled("ZEN-n: <failing
  line>")`, naming its CI ticket. The hook refuses a third rerun unless the command
  names a ticket.
- **The parent merges by turning on auto-merge,** after it reads the helper's final
  report: `gh pr merge <pr> --auto --squash --match-head-commit <sha it read>`. A helper
  never turns it on. The hook refuses a push to a branch whose PR has auto-merge on:
  turn it off, push, and have the parent read the PR again.
