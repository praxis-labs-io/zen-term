# zen-term: project rules

Native macOS terminal. Swift + SwiftPM + AppKit over
libghostty (the sole backend, embedded as `GhosttyKit`).

## The docs

**Docs live in two folders.** `docs/` says how ZenTerm works and is used. `planning/` holds plans,
ideas, product decisions and dated reports, and nothing under it says what the app does today. The
READMEs of `apps/ios`, the iPhone app, and `bridge/`, which phone apps connect to, sit beside their
code. Each says how to run it and see a change. **Each part has an `AGENTS.md` beside its code, and you read
it before you change that part.** Longer docs for a part
live in its own `docs/` folder. No other top-level folder holds docs, and only
`README.md`, `SECURITY.md` and this file sit at the root. Where a doc sits says what it is and how
long it stays true:

| Folder                 | Holds                                                    | Kept true by                              |
| ---------------------- | -------------------------------------------------------- | ----------------------------------------- |
| `docs/*.md`            | what people who build against ZenTerm read               | the change that makes it wrong            |
| `docs/config/*`        | the reference config files users open                    | the change that makes it wrong            |
| `<part>/AGENTS.md`     | how to run that part, where code goes, and its traps     | the change that makes it wrong            |
| `<part>/docs/*`        | how that part works, and its traps                       | the change that makes it wrong            |
| `planning/specs/*`     | one spec per epic, while the epic is in flight           | the epic's pull requests, deleted at ship |
| `planning/ideas/*`     | concepts being tried, with nothing scheduled             | whoever is trying it, moved or deleted    |
| `planning/product/*`   | who ZenTerm is for and how to describe it                | Drew's product decisions                  |
| `planning/research/*`  | dated reports that inform a decision                     | nothing: it is true on its date           |
| `planning/evals/*`     | dated findings on how agents use `zen`, one file per day | nothing: it is true on its date           |
| `docs/release-notes/*` | one curated file per version                             | nothing: a shipped one is never edited    |
| `docs/images/*`        | the README's screenshots                                 | the change that makes one wrong           |

The guides are `apps/macos/AGENTS.md`, `apps/linux/AGENTS.md`, `apps/ios/AGENTS.md`, `cli/AGENTS.md` and
`core/AGENTS.md`. Each links its part's docs.

A new doc goes in the folder that matches. Add a folder only for a kind of doc none of these
holds, and add its row here. The website, the README and published links read `docs/config/`,
`docs/release-notes/` and the reference docs by path, so moving one breaks a link outside this
repo.

**A tracker, a spec page, a designs page or a page of another kind starts from `zen page new`.** The
templates ship with the app, in `cli/Sources/AgentSetup/Pages`, and `zen guide show` says which to
pick. Each is a starting point: change the copy to what was asked for. The design canvas,
`planning/ideas/zen-design/`, does not ship, and its `RECIPE.md` says how to use it.

### Reference docs

**A reference doc describes what is true today.** If a change makes one wrong, the change fixes
it. It never describes cancelled features, speculative work, or how something used to be. Those
belong in a spec, a research report or the commit.

| File                              | Holds                                                              |
| --------------------------------- | ------------------------------------------------------------------ |
| `apps/macos/docs/terminals.md` | the terminal contract, and what Ghostty does and doesn't do |
| `apps/macos/docs/layout.md` | panes, tabs, workspaces and windows |
| `apps/macos/docs/agent-state.md` | agent state and when it asks for the person |
| `apps/macos/docs/pages.md` | web pages in panes |
| `apps/macos/docs/keys-and-config.md` | the path of a key, settings and the sockets |
| `apps/macos/docs/server.md` | talking to ZenTerm Server, and the saved layout |
| `cli/docs/worktrees.md` | worktrees and commands on a machine |
| `core/docs/storage.md` | what goes in `~/.zenterm`, and how to write it |
| `apps/macos/docs/swift-conventions.md` | AppKit and Swift traps past what a linter catches                  |
| `apps/macos/docs/testing.md` | what to test, and the traps in testing AppKit |
| `apps/linux/docs/platform.md` | what GTK, Ghostty and WebKitGTK do on Linux |
| `apps/linux/docs/pending-commands.md` | the commands Linux lacks, and the plan for each |
| `core/docs/design-system.md` | the design rules both desktop apps follow |
| `apps/macos/docs/components.md` | which Mac primitive to use for what |
| `apps/macos/docs/releasing.md` | `bin/release`, versioning guards, notarization, Sparkle            |
| `apps/macos/docs/third-party-notices.md` | re-probing the notices after a ghostty pin move                    |
| `docs/control-protocol.md`        | the control socket wire contract `zen` speaks                      |
| `docs/nvim-navigator-protocol.md` | the nav socket wire contract                                       |
| `docs/nvim-theme-protocol.md`     | the published theme contract                                       |
| `docs/CONTRIBUTING.md`            | what an outside contributor reads: setup, the gate, the boundaries |

**Reference docs accumulate stale detail, so they hold only what is load-bearing now.**
No history, rejected designs, measurements, ticket ids, UI copy reasoning, or anything
already in `docs/config` or this file. The why of a change goes in the commit or pull
request. A change that adds to one of these docs rereads it for something stale first: a
line that stopped being true, or that now lives in `docs/config` or this file. Cut that.
Never delete a true, load-bearing line to buy room for another one. User-facing guides
live on the website, not in `docs/`.

### Specs

**An epic's spec lives in `planning/specs/<epic>.md`, committed, while the epic is in flight.**
It holds the decisions, the model, the protocol and the tickets with their done-when
lines, and the tickets are written from it. A ticket's pull request updates the spec
when the code departs from it. A spec describes what will be true, so never read one as what
the app does today. When the epic ships: fold what stays true into
the docs of the part it changed, then delete the spec. It never goes in Linear. **Linear holds the
work to be done**: each ticket names its change and its done-when lines, and points to the
spec for the why.

### Research and agent evals

**A dated doc says its date and is not updated.** Later findings go in a new file. An agent
eval is named for its day, `planning/evals/YYYY-MM-DD.md`, with one heading per agent, and
follows `planning/evals/TEMPLATE.md`. `bin/agent-eval` prints the Claude scorecard. When a
finding changes how ZenTerm works, the reference doc changes too.

## Build / run / test

Terminal-native. Xcode must be installed for the toolchain, but you never open it
(`open Package.swift` only for a debugger or Instruments session).

- `bin/build-ghosttykit` once per machine, and again whenever the ghostty pin, the
  zen-server pin, a `patches/ghostty-*.patch`, `bin/lib/ghostty-patches.sh`, or the script changes. `bin/run`, `bin/check` and
  `bin/release` refuse a GhosttyKit built from other inputs (`bin/build-stamp`).
- `bin/build-zenterm-core` once per machine, and again whenever `core/`, `mise.toml`, `bin/lib/zenterm-core.sh`,
  or the script changes. Needs `mise`. It builds the shared Rust crate `core/crates/zenterm-core`
  into `Frameworks/ZenTermCoreFFI.xcframework` and generates UniFFI Swift bindings under
  `core/ZenTermCore/Sources/ZenTermCore/zenterm_core.swift`. The same three scripts refuse a
  missing or stale `ZenTermCore`.
- `bin/build-zenterm-server` once per machine, and again whenever the zen-server pin,
  the ghostty pin, `mise.toml`, a `patches/ghostty-*.patch`, `bin/lib/ghostty-patches.sh`,
  `bin/build-ghosttykit`, or the script changes. Needs `mise` and a current GhosttyKit.
  It builds the Mac server and the Linux payloads. The same three scripts refuse a
  missing server or payload, or one built from other inputs.
- `bin/run` (build and launch, filters linker noise) / `swift build` / `swift test`
- `bin/check` is **the macOS gate** (mirrors the macOS CI jobs): `bin/lint`, script tests, build and test.
  The script tests in `bin/tests` need Node.js 22 or newer on PATH. The CI Lint job runs
  `bin/lint` and the script tests. After the local build, `bin/check-warnings`
  fails on any compiler warning from
  the `Sources` or `Tests` of `apps/macos` and `cli`, because `.treatAllWarnings` leaves an isolation warning in a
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
  --strict` and `swiftlint --strict` (the version `mise.lint.toml` pins) over the `Sources`
  and `Tests` of `apps/macos` and `cli`, or the files named. `bin/lint --fix` auto-applies fixes. The
  pre-commit hook in `.githooks` runs it on staged Swift files. Every SwiftLint rule is an
  error, and its message says why. `.swiftlint/baseline/<rule>.json` holds the violations
  older than its rule, and nothing adds an entry: fix a new violation, or disable it at its
  line with a one-line why. An entry the tree no longer violates fails too
  (`bin/lint --prune <rule>`), and `bin/lint --move <old> <new>` keeps a moved file's
  entries. A whole-tree run greps `docs/`, `planning/` and `README.md` for the copy rules. The tests use the limits below. `bin/check` and
  `bin/ci-test` run tests with `--no-parallel`. A whole-tree run also
  fails a branch that makes a type listed in `bin/oversized-types.txt` longer than on its
  merge base with `origin/main`: move code out of the type first. It also fails a listed
  type that has dropped to the file's threshold: delete its line. It also runs
  `bin/check-integration-test-counts` against `bin/integration-test-counts.txt`, failing when
  a file under `apps/macos/Tests/IntegrationTests/` adds a test, drops below its listed count, or is
  unlisted while declaring tests. It also runs `bin/check-path-lists`, failing when a path that
  CI's filter, the pre-commit hook or `.swiftlint.yml` names matches no file, and when the Linux
  app's code names a file outside `apps/linux` and `core` that the filter's `linux_app` list does
  not. `bin/check` and CI run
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

**Unit tests cover pure logic.** Use injected dependencies and deterministic clocks.
Keep live windows, WebKit, terminal surfaces, servers, and event polling in
`IntegrationTests`. Each new integration test needs explicit scope in the work item.
Use one or two smoke tests per external contract.

**Inject dependencies through initializers.**
`bin/lint` rejects new `ForTesting` identifiers in `apps/macos/Sources/` and `cli/Sources/`, new calls to `ForTesting` hooks in `apps/macos/Tests/` and `cli/Tests/`, new `Process()` launches, AppKit view layout, `.subviews` walks, or `MountedTab` mounts in unit tests, and inline `swiftlint:disable` directives for test-boundary rules. Review flags new integration tests, `ForTesting` hooks, and AppKit view assertions.

**Tests use deterministic timing.** Drive an injected clock or drain queued work.
Reserve `waitUntil` for integration tests that await an external event. The unit tier
has a 5 s per-test limit and a 90 s summed duration limit. The integration tier has a
10 s per-test limit and a 180 s summed duration limit. `bin/check-test-times` enforces
both limits per tier. `bin/check` uses the default 10 s per-test limit for the combined run.
The 180 s is a ceiling for one run, which a slow machine can reach. The median judges growth:
on `main`, `bin/check-integration-test-median` fails when the median sum of the last 10 runs
passes 135 s. Then cut or speed up integration tests.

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

The failures behind each of these are in `apps/macos/docs/testing.md`.

**A runbook is handed over in chat, never written to disk** (the `runbook` and
`interactive-runbook` skills). A new chord always gets a line, because a keyboard
path crosses `KeyInterceptor`'s event monitor _before_ the responder chain and no
view-level test covers that.

## Shared rules: one copy, in zenterm-core (load-bearing)

**A rule both apps need lives once, in `zenterm-core`, and each app draws its own view
over it.** A rule decides something: an order, a name, a refusal, a state. Neither app
gets a new rule of its own: it goes in `zenterm-core`, even when one app needs it today. A rule the
Mac already has is ported from the Mac's Swift, never from Linux's copy.

**Look in `core/ownership.json` first.** It has a row per rule: its ticket, the core
module it belongs in, the Mac and Linux code it replaces, and whether it is `pending` or
`moved`. It also lists the Linux files that stay platform code, with a reason, and the
files that mix views and rules.

`bin/check-rule-ownership` holds this, and `bin/lint` runs it on a whole-tree run. The
pre-commit hook runs it when `apps/linux/`, `core/`, `apps/macos/Sources/` or `cli/Sources/` files
are staged, and `.claude/hooks/refuse-rule-copy.py` refuses the same edits as Claude Code makes them. It fails:

- a file under `apps/linux/crates/zenterm-linux/src` with no UI code and no row. UI code means
  code that names a GTK, GDK, Pango or Ghostty widget item outside a `use` line. A `glib`,
  `gio` or `prelude` name does not count;
- a Linux file a `pending` row lists, or one that mixes views and rules, with more lines of
  non-test code than on its merge base with `origin/main`, under its old name after a
  rename. A file new since then starts at none. Move code out first, then make the change;
- a `moved` row whose named types or functions its file, or a file new since the merge
  base, still declares. A thin caller may stay under another name. Each listed file names
  at least one declaration, and a `moved` row's Linux file that stays needs UI code or
  another entry;
- a listed path or a `pending` row's name that no longer exists, so a rename updates the row;
- a `zenterm-core` module with no row, and a core crate that depends on a UI library.

When a ticket moves a rule, it sets its row to `moved` in the same pull request.

## Architecture: the seam (load-bearing)

- `apps/macos/Sources/TerminalKit/` owns the seam (`TerminalSurface` protocol + types) and the
  libghostty backend. It is the **only** target that depends on `GhosttyKit`.
- `apps/macos/Sources/ZenTerm/` is the chrome. It depends on no backend (`TerminalKit`, `PaneKit`,
  `TabKit`, `LayoutKit`, `WorktreeKit`, `AppLog`, Sparkle, and `ServerKit` for its launch types and a server's names) and must never `import GhosttyKit`. `TerminalKit` imports it with `internal import`, so no
  public `TerminalKit` API can expose a ghostty type. The package graph does not stop another
  target from importing it; the `ghostty_below_seam` lint rule does. `ghostty_names_above_seam`
  keeps libghostty's `GHOSTTY_` and `ghostty_` names out of the chrome too.
- `apps/macos/Sources/PageKit/` is the only source target that imports `WebKit`, and `webkit_below_seam`
  holds it there: the chrome reaches a page through `PageSurface`.
- `zen` and every target in `cli/Sources` also build for Linux. An Apple-only import there needs
  `#if canImport`. `Digests` stands in for CryptoKit, and `Mutex` for `OSAllocatedUnfairLock`. A Mac build
  doesn't catch a break.
- A rule in `zenterm-core` takes `Platform` as a value, never `cfg(target_os)`. One test run then covers
  both apps, and CI tests the core only on Linux.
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
  (the app's own library) and never in tests.

- **Read `apps/macos/docs/swift-conventions.md` before touching window sizing, event routing,
  layers, config live-apply, or interaction tests.** Add to it when a new trap bites.

## Copy (load-bearing)

**These rules govern any word a person outside the project reads:** in-app copy
(toasts, empty states, button labels, Settings captions, errors), `docs/config/*`, the
README, and release notes (curated for the person downloading, not a git log).

- **`bin/lint` rejects an em dash, a hype word and "Are you sure?"** in a Swift string, `docs/`,
  `planning/` and the README, and a modifier glyph before a key in a chrome string. Titles take a colon.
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

**`core/docs/design-system.md` is the chrome's design system:** color roles, ink, fills,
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

- **Address statuses, labels, and projects by name, never a UUID.** `save_issue` takes
  `state: "In Review"` and `addLabels: ["Bug"]` directly. Hardcoded ids are
  banned: a workspace move invalidates them, and names survive it.
- **Branch names come from the ticket's `gitBranchName` field, verbatim.** Do not
  abbreviate the slug, and do not add or drop a prefix. Reference the issue id in
  commits and PRs so Linear auto-links.
- **A PR that resolves a GitHub issue says `Closes #N` in its body.** A `ZEN-`
  reference never closes a GitHub issue. Before opening a PR, check
  `gh issue list` for one it resolves.
- **Projects are epics only; standalone tickets carry no project.** Every ticket needs a
  priority, a status, and at least one work-kind label (`Bug`, `Feature`, `Improvement`,
  `Performance`, `Hygiene`, `Infra`, `Chore`, `CI`, `Release`, `Website`). CI flakes get
  the `CI` label, as "How a PR gets to main" says.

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

The **`ship-feature` skill** owns the PR workflow. Cutting a public release is the
**`release` skill**, over `apps/macos/docs/releasing.md`.

**Neither runs on its own.** A feature looking finished is not the trigger; Drew
asking to ship it is. Say the work is ready and stop there.

- **Follow-up tickets:** Suggest a Linear ticket only for a complex or risky
  finding, and file it only when Drew agrees. Never leave an in-code `TODO`.
- **Status:** you drive Backlog to Todo to In Progress. The GitHub integration moves
  In Review and Done on its own once a PR is ready or merged, so do not set those by
  hand.

For a docs-only change (`AGENTS.md`, `docs/`, `planning/`, a skill) or a genuinely
trivial tweak (a one-line constant), skip the ceremony entirely and commit straight
to main.

### How a PR gets to main

- **Local checks:** Run `bin/lint` and the suites the change covers. CI runs the
  rest. Agents never run `bin/check`; it is for Drew and `bin/release`.
- **Required checks:** `Unit Tests`, `Integration Tests`, `Lint`, `Linux zen`,
  `Linux app`, `zenterm-core (Linux)`, `Bridge` and `iPhone app`. Docs, `planning/`, skills, `apps/linux`, `apps/ios` and
  `bridge/` alone use Ubuntu skip steps for the macOS tests and skip `Linux zen` and
  `zenterm-core (Linux)`. `bin/ci-changes` is the filter: it lists the paths that run `Linux app`,
  `Bridge` and `iPhone app`. `Linux app` runs for `apps/linux`, `core`, its build inputs and the files of
  `apps/macos` and `cli` it compiles in or tests against, and is skipped otherwise.
  A skipped check counts as passed. Changes under `docs/config/` run the macOS builds and tests
  because `ReferenceConfigTests` reads those files. A push to `main` that changes only `docs/` folders,
  `planning/`, `AGENTS.md` files, `README.md` or `ROADMAP.md` starts no CI run, unless it changes `docs/config/`. `Bridge` and `iPhone app` run when a
  change touches `bridge/`, `apps/ios` or a file of the Mac app's they read, `Bridge` also for
  `bin/phone-bridge`, `bin/lib/phone-bridge.mjs` and `bin/tests/phone-bridge.mjs`, and are skipped otherwise. `Integration Tests Median` runs on `main` only and is not required.
- **Wait for CI:** Use `bin/wait-ci` from the branch's worktree instead of
  `gh pr checks --watch`. It waits for the PR head to match `HEAD`, then for the
  required checks. Exit 2 means a merge conflict.
- **Auto-merge overrides `ship-feature`’s “Never merge” rule only when Drew asks**
  for a specific PR or a whole wave. The parent agent, never a helper, reviews each
  PR’s final report and enables `gh pr merge <pr> --auto --squash --match-head-commit <reviewed-sha>`.
- **Merge main into a PR only when GitHub reports a conflict.** The ruleset
  accepts branches behind main.
- **Track CI flakes in Linear** under the `CI` label, even if a rerun passes.
  Comment on the test's ticket or create one if none exists. Include the PR,
  run, test name, and failing line.
