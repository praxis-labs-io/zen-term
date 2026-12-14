# CI and test suite overhaul

## Status

In flight. This spec defines the overhaul of ZenTerm's test architecture, CI pipeline, permanent anti-bloat guardrails, and the closeout of the **Codebase cleanup** (`P-ZEN-100`) project. Update this file when implementation departs from it. Delete it once the epic ships and its architectural decisions move into `docs/architecture.md`.

## Problem

CI takes 8.5 to 10.6 minutes on a normal code PR, 16 to 19.4 minutes when `vendor/zen-server` changes, and 23 to 41 minutes when a flake triggers a retry (measured across 150 CI runs from Dec 10 to Dec 13). Because CI is the shipping gate for agents (`bin/wait-ci`), every PR sits blocked on those runs.

The root cause is not GitHub Actions queueing (median queue time is 3 s, p90 is 11 s, `Lint` takes 23 to 46 s). The root cause is test-suite bloat and redundant CI work:

1. **Test volume exceeds source volume in the wrong layer.** The repo has 78,069 lines of production code across 701 files and 97,670 lines of test code across 694 files (1.25x ratio, 5,334 tests). `ZenTermTests` alone holds 76,996 lines (79% of all test code) and 4,253 tests across 479 files, backed by 378 `ForTesting` hooks in `Sources/` referenced across 247 test files.
2. **Test compilation dominates CI builds and runs 3 times per push.** Measured on PR run `49173816933`, `swift build --build-tests` took 220.2 s per shard: 87.3 s (40%) in `ZenTermTests-product`, 60.5 s (27%) in `ZenTerm`, ~48 s (22%) in other test products, and ~12 s (5%) across all non-app libraries combined.
3. **The SwiftPM cache starves on `main`.** `Save SwiftPM` runs only on `push` to `main`, on shard 1, after tests succeed. On Dec 13, 7 of 16 `main` pushes (44%) failed (4) or were cancelled by a newer merge (3) and never saved `.build`. Subsequent PRs restored stale caches and rebuilt most of the graph for 200 to 297 s per shard. Seventeen `spm-*` entries (560 to 603 MB each) occupy ~9.95 GB of the 10 GB cache quota.
4. **Window and live-process suites drive 87% of test runtime and nearly all flakes.** Measured on PR run `49173816933` (527.1 s serial across 5,314 tests):
   - `WindowTestCase` and `WindowController` (150 files, 34,506 lines, 1,562 tests): **235.8 s (45%)**
   - Live `zen-server` processes (37 files, 4,894 lines, 125 tests): **156.7 s (30%)**
   - Live `WKWebView` / `PageKit` (~15 files, ~2,000 lines): **~40 s (8%)**
   - Live `GhosttySurface` (25 files, 2,752 lines, 127 tests): **24.8 s (5%)**
   - Real `git` / sockets / subprocesses (~11 files): **~25 s (5%)**
   - Pure logic and headless unit (~380 suites, ~3,000 tests): **~45 s (8%)**
5. **Sharding is unbalanced and repeats expensive setup.** `bin/ci-test-shard` only tracks XCTest timings in `bin/test-timings.tsv`. Swift Testing accounts for 45% of test time (237.2 s) and is weighed at `cases * 0.1 s`, creating a 67 s spread between Shard 1 (210 s) and Shard 3 (143 s). Every shard also repeats `Restore SwiftPM` (23 to 43 s), `brew install bash` (9 to 23 s for one test), and `swift test list` (10 to 17 s). When `vendor/zen-server` bumps, all 3 shards miss cache and compile Rust and Zig for 426 to 514 s each. Docs-only PRs still run all 3 shards for 6 to 7.4 minutes.
6. **Prose rules failed to prevent regrowth.** `AGENTS.md` required one window test per wiring path, `bin/lint` allowed inline `swiftlint:disable` comments (11 new `window_controller_in_tests` disables landed in the last few days), and `bin/check-test-times` only capped individual tests at 10 s while ignoring total suite growth.

## Target state (done when)

- CI wall-clock time on a typical code PR is **under 4 minutes** end to end, measured across 10 consecutive runs on `main` and PRs.
- Docs, specs, and skills-only PRs pass CI in **under 45 seconds** without running `Build & Test`.
- `ZenTermTests` drops by **30,000 to 40,000 lines** (removing low-value chrome, UI micro-tests, and redundant `WindowTestCase` suites) and every `ForTesting` hook in `Sources/` has a test caller.
- All surviving live-window, live-server, live-Ghostty, live-WebKit, and real-`git` tests live in one `IntegrationTests` target.
- Unit test targets run in parallel in **under 30 s total** (0.5 s per-test cap). `IntegrationTests` runs in **under 90 s total** (5 s per-test cap).
- All five anti-regrowth guardrails are enforced in `bin/lint`, `bin/check-test-times`, and `AGENTS.md`.
- `P-ZEN-100` (**Codebase cleanup**) is closed with its 19 `Fixes` tickets triaged.

## Decisions

1. **Cull instead of migrating 150 window suites.** Do not port 1,558 `WindowTestCase` tests into unit tests one by one. Keep pure logic tests for real invariants (state machines, parsers, writers, routing, protocols, pane trees) and keep ~15 to 25 smoke wiring tests for silent-if-dead paths (`KeyInterceptor`, main menu, control socket). Delete the rest and their `ForTesting` hooks.
2. **Quarantine heavy tests in one `IntegrationTests` target.** Unit test targets (`ZenTermTests`, `ServerKitTests`, `TerminalKitTests`, `PageKitTests`, `zenTests`, leaf targets) cannot depend on `ServerTestSupport` or use windows, spawned servers, libghostty surfaces, `WKWebView`, or `waitUntil`. The compiler and SwiftLint enforce that boundary.
3. **No inline `swiftlint:disable` on test-boundary rules.** A rule an agent can bypass with a comment is not a boundary. `bin/lint` rejects inline disables of test-boundary rules and bans new `ForTesting` identifiers in `Sources/`.
4. **Static time budgets, never merge-base count diffs.** `ZEN-1199` rightly deleted merge-base test-count gates because they broke open branches when `main` moved. `bin/check-test-times` enforces static per-test and total-suite wall-clock ceilings per tier instead.
5. **Save SwiftPM cache right after `swift build` on `main`.** Cache freshness should not depend on flaky tests passing or on avoiding rapid-merge cancellation during a 5-minute test run. Prune `spm-*` entries down to the latest 4 `main` commits so the 10 GB quota never evicts `ghosttykit` or `zenterm-server`.
6. **Collapse 3 shards once tests fit under 2 minutes.** Sharding exists only because serial tests took 8.7 minutes. Once unit tests run in parallel (<30 s) and trimmed integration tests run in <90 s, 1 Build & Test job (or 2 clean jobs if measured faster) eliminates 3x redundant builds, 3x `zen-server` rebuilds, and shard balancing.
7. **Defer `Later: modules` until after the cull.** Re-measure `ZenTerm` build time after `ZenTermTests` shrinks and SwiftPM cache saves stay fresh. Only split `ZenTerm` into `ZenCore` / `ChromeKit` / `Features` if `ZenTerm` compilation is still a bottleneck then.
8. **Close `P-ZEN-100` (Codebase cleanup).** Milestones 1 to 3 are complete. Triage the 19 `Fixes` tickets into durable projects and cancel the superseded window-test and speculative decomposition backlogs.

## Test suite cull audit

Measured counts from the current tree (`Tests/` = 694 files, 97,670 lines, 5,334 tests; CI runtime from run `49173816933` = 527.1 s):

| Bucket | Current files / lines / tests | CI runtime | Action | Target |
| --- | --- | ---: | --- | --- |
| `ConfigFanOutDifferentialTests` | 1 / 342 / 18 | 36.2 s | Delete (replace with 50 ms config-diff unit check if needed) | 0 s |
| `ZenTermTests/UI/` (window + headless micro-tests) | 59 / 5,699 / 309 | ~18 s | Delete AppKit control micro-tests; keep pure model tests (`PickerList`, `ProcessIcon`, `ShortcutCapture`, `FieldSuggestions`) | ~10 files, <1 s |
| `ZenTermTests/Features/Settings/` (window suites) | 17 / 3,394 / 156 | ~35 s | Delete window suites (including `KeybindCaptureFlowTests` 14.8 s); keep pure config and conflict logic tests | ~2 files, <1 s |
| `ZenTermTests/App/` (window suites) | 41 / 9,319 / 403 | ~85 s | Delete redundant `WindowController` tests; move ~10 smoke wiring tests (`KeyInterceptor`, menu, control socket) to `IntegrationTests` | ~10 smoke tests |
| `ZenTermTests/Features/*` (window suites: `Sidebar` 7, `Agents` 11, `Workspaces` 8, `ToolFloats` 4, `TerminalModes` 6, `Worktrees` 3, `Palette` 4, `Panes` 4, `Tabs` 3, `Toasts` 2, `Updates` 3, `KeepAwake` 2, `Machines` 2, `Diagnostics` 1) | 60 / 15,752 / 676 | ~80 s | Delete window suites and their `ForTesting` hooks; preserve pure logic tests already extracted; move at most ~5 to 10 high-value smoke tests to `IntegrationTests` | ~5 to 10 smoke tests |
| Live `zen-server` (`ServerKitTests`, `ZenTermTests`, `zenTests`) | 37 / 4,894 / 125 | 156.7 s | Move to `IntegrationTests` and trim to 1 to 2 contract tests per seam (start, keep, reattach, remote run, shell integration, teardown) | ~12 to 15 suites, ~45 s |
| Live `WKWebView` / `PageKit` (`PageKitTests`, `ZenTermTests`) | 19 / 1,944 / 109 | ~40 s | Keep pure parsing/routing tests in `PageKitTests`; move live `WKWebView` contracts to `IntegrationTests` and consolidate | ~5 suites, ~15 s |
| Live `GhosttySurface` (`TerminalKitTests`, `ServerKitTests`, `ZenTermTests`) | 25 / 2,752 / 127 | 24.8 s | Move to `IntegrationTests` and consolidate redundant surface boot cases | ~8 suites, ~12 s |
| Real `git` / sockets / subprocesses | ~11 / ~2,500 / ~140 | ~25 s | Move real-process tests to `IntegrationTests`; keep canned-git unit tests in unit targets | ~4 suites, ~8 s |
| Pure logic and headless unit (`Core/`, `PaneKit`, `TabKit`, `ControlProtocol`, `AgentSetup`, `AppLog`, `zenTests`, pure feature models) | ~380 / ~47,000 / ~3,000 | ~45 s serial | Keep and run in parallel after isolating `FakeRunner` | <25 s parallel |

## Five anti-regrowth guardrails

1. **Physical `IntegrationTests` target in `Package.swift`.** Only `IntegrationTests` depends on `ServerTestSupport` or live surface/browser helpers. `.swiftlint.yml` bans `WindowController(`, `WindowTestCase`, `NSWindow(`, `WKWebView`, `GhosttySurface(`, `TestServer`, and `waitUntil(` in all unit test targets, excluding only `Tests/IntegrationTests/`.
2. **Ban new `ForTesting` hooks in `Sources/`.** Add a `for_testing_hook` custom rule in `.swiftlint.yml` matching `ForTesting` in `Sources/`, baselining only hooks that survive the cull. Require dependency injection through `init` for new seams.
3. **Reject inline `swiftlint:disable` on test-boundary rules.** `bin/lint` fails if any file disables `window_controller_in_tests`, `for_testing_hook`, `real_time_wait_in_tests`, or the unit-target live-resource rules.
4. **Static suite-level time budgets in `bin/check-test-times`.** Unit tests: 0.5 s per test and 30 s total. `IntegrationTests`: 5 s per test and 90 s total. No merge-base count comparisons.
5. **Updated `AGENTS.md`, `docs/CONTRIBUTING.md`, and review bar.** Delete the "one window test per wiring path" mandate. Unit tests cover pure logic by default. `IntegrationTests` additions require explicit ticket scope (1 to 2 smoke contracts per external seam). Code review flags new `IntegrationTests`, `ForTesting` hooks, or view-hierarchy tests. CI posts a PR summary table of build time, unit time, and integration time.

## Closeout of Codebase cleanup (`P-ZEN-100`)

`P-ZEN-100` is closed (`Completed`, 0 open issues remaining, verified 2026-12-13). Milestones 1, 2, and 3 were already 100% complete. Of the 74 open tickets at closeout:

- **Canceled (63 tickets):**
  - `On demand: window tests` (8 of 8): `ZEN-1048`, `ZEN-1050`, `ZEN-1051`, `ZEN-1074`, `ZEN-721`, `ZEN-1043`, `ZEN-976`, `ZEN-1030`.
  - `On demand: decomposition` (34 of 34): superseded or speculative refactors (`bin/oversized-types.txt` still guards oversized types).
  - `Later: modules` (5 of 5): `ZEN-1006`, `ZEN-1019`, `ZEN-1022`, `ZEN-1025`, `ZEN-1029`.
  - `Later: Swift 6` (8 of 8): `ZEN-991`, `ZEN-1031`, `ZEN-1033`, `ZEN-1036`, `ZEN-1037`, `ZEN-1038`, `ZEN-1039`, `ZEN-1042`.
  - Obsolete or speculative `Fixes` (8 of 19): `ZEN-989`, `ZEN-983`, `ZEN-847`, `ZEN-846`, `ZEN-751`, `ZEN-752`, `ZEN-720`, `ZEN-1014`.
- **Moved to durable projects (11 confirmed real bugs, perf, release, and CI issues):**

| Ticket | Title | Destination project |
| --- | --- | --- |
| `ZEN-1192` | `zen-server`: Find why `setup-zig` hung macOS CI for 30 m | **CI** |
| `ZEN-845` | Never let a release's build number go down | **Release & Distribution** |
| `ZEN-982` | Label user themes Dark or Light by their background | **Polish & Bugs** |
| `ZEN-986` | Let a branch named default or current be a worktree base | **Polish & Bugs** |
| `ZEN-987` | Walk the process table once per turn when panes close | **Performance and Code-Quality** |
| `ZEN-748` | Reap each pane's own shell session on close | **Performance and Code-Quality** |
| `ZEN-988` | Write config, workspaces and SSH hosts off the main thread | **Performance and Code-Quality** |
| `ZEN-990` | Bound `GitRepoStatus` refresh like the other git probes | **Performance and Code-Quality** |
| `ZEN-984` | Read both sockets with one line reader, so a signal can't drop a held vim | **Performance and Code-Quality** |
| `ZEN-844` | Refuse GhosttyKit or ZenTerm Server built from mismatched submodule | **Performance and Code-Quality** |
| `ZEN-1015` | Small Swift fixes from the December audit (`LogFileSink`, double icon tick) | **Performance and Code-Quality** |

## Tickets

### Phase 0: Close out `P-ZEN-100` (Done)

#### T0. Close out Codebase cleanup (`P-ZEN-100`) and triage its real bugs and perf fixes [DONE]
- Moved 11 confirmed bug, perf, release, and CI tickets (`ZEN-1192`, `ZEN-845`, `ZEN-982`, `ZEN-986`, `ZEN-987`, `ZEN-748`, `ZEN-988`, `ZEN-990`, `ZEN-984`, `ZEN-844`, `ZEN-1015`) to durable projects.
- Canceled 63 obsolete and speculative tickets across `Fixes` (8), `On demand: window tests` (8), `On demand: decomposition` (34), `Later: modules` (5), and `Later: Swift 6` (8).
- Marked `P-ZEN-100` Completed with 0 open tickets.

### Phase 1: Immediate CI plumbing relief (In Review)

#### T1. Save SwiftPM cache right after build on `main`, prune old entries, cache bash, and skip Build & Test on docs-only PRs [`ZEN-1314` · PR #803 · In Review]
- Split `bin/ci-test` (`--skip-build`) and `ci.yml` so `Save SwiftPM` runs on `push` to `main` right after `swift build --build-tests` and `bin/check-warnings` pass, before `swift test` starts.
- Prune `spm-*` caches beyond the latest 4 `main` commits in a parallel `push`-only `prune-caches` job.
- Cache Homebrew `bash` and `ncurses` across shards (moved here from T2 so T1 and T2 do not conflict on `.github/workflows/ci.yml`).
- Add a `changes` job in `ci.yml` that diffs the checked-out PR merge commit so PRs changing only `docs/`, `specs/`, `.agents/`, `README.md`, `AGENTS.md`, `CLAUDE.md`, or `LICENSE` (excluding `docs/config/*`) run on `ubuntu-latest` while keeping all three required `Build & Test` check names green.
- **Done when:** A `main` push whose test step fails still saves a fresh `spm-*` cache; total Actions cache stays under 4 GB; a docs-only PR finishes CI in under 45 s; a code PR right after a `main` push builds in under 60 s; `Install bash` disappears from cached shard critical paths.

#### T2. Weigh Swift Testing suites in `bin/ci-test-shard` and refresh `bin/test-timings.tsv` [`ZEN-1315` · PR #802 · In Review]
- Taught `bin/ci-test-shard timings` to parse Swift Testing `Suite <name> passed|failed after <sec> seconds` lines (including ANSI escapes, GitHub Actions log/timestamp prefixes, and `with N known issues.`), and refreshed `bin/test-timings.tsv` (647 rows: 386 XCTest classes + 261 Swift Testing suites).
- **Done when:** Shard spread across the 3 shards drops from 67 s to under 20 s on `main` / PR CI.

### Phase 2: Quarantine `IntegrationTests` and cull bloated suites

#### T3. Create the `IntegrationTests` target and quarantine live-server, Ghostty, WebKit, and real-`git` tests
- Add `.testTarget(name: "IntegrationTests", ...)` in `Package.swift`.
- Move `ServerTestSupport` dependency and live `zen-server`, `GhosttySurface`, `WKWebView`, and real-`git` test files into `Tests/IntegrationTests/`.
- Keep pure protocol, parser, and state-machine tests in their unit targets (`ServerKitTests`, `TerminalKitTests`, `PageKitTests`, `zenTests`, `ZenTermTests`). Keep the suites that import `GhosttyKit` in `TerminalKitTests` and defer the remaining window suites to T5.
- **Done when:** Unit test targets have zero dependency on `ServerTestSupport`, `swift test --filter IntegrationTests` runs the quarantined suites, and all remaining tests pass.

#### T4. Cull `ConfigFanOutDifferentialTests`, `ZenTermTests/UI/` micro-tests, and `Settings/` window suites
- Delete `ConfigFanOutDifferentialTests.swift` (36.2 s), low-signal `Tests/ZenTermTests/UI/` AppKit view micro-tests, and the 17 `Features/Settings/` window suites.
- Retain pure logic tests (`ChromeThemeDeriverTests`, `PickerListTests`, `ProcessIconTests`, `ShortcutCaptureTests`, `FieldSuggestionsTests`, config parsers, keybind conflict tests).
- Delete every `ForTesting` hook in `Sources/` left unreferenced by this cull.
- **Done when:** `ZenTermTests` shrinks by at least 7,500 lines, serial test time drops by at least 75 s, and `bin/lint` plus CI pass with no stale baselines.

#### T5. Cull `ZenTermTests/App/` and `Features/` `WindowTestCase` suites down to a small smoke wiring set
- Audit the 101 remaining `WindowTestCase` / `WindowController` files across `App/` (41) and `Features/` (60).
- Move 10 to 20 smoke wiring tests (`KeyInterceptor` chord routing, main menu wiring, control socket wiring) into `Tests/IntegrationTests/WindowWiring/`.
- Delete the remaining window suites, `WindowTestCase` scaffolding no longer needed in unit targets, and all orphaned `ForTesting` hooks in `Sources/`.
- **Done when:** No `WindowTestCase`, `WindowController(`, or `NSWindow(` references remain in `Tests/ZenTermTests/`. `ZenTermTests` drops by at least 20,000 more lines. Every remaining `ForTesting` hook has a test caller. Lint and CI pass.

#### T6. Consolidate live `zen-server`, Ghostty, and `WKWebView` suites inside `IntegrationTests`
- Trim redundant process/surface/WebKit boot cases across the 37 `zen-server`, 25 Ghostty, and 19 WebKit suites down to 1 to 2 sharp contract tests per external seam.
- Move pure edge-case assertions into fast unit tests where they do not need a live process or browser.
- **Done when:** `IntegrationTests` finishes in under 90 s serial on CI with zero new flakes across 5 consecutive runs.

### Phase 3: Parallel unit tests and collapse CI shards

#### T7. Enable parallel `swift test` for unit test targets
- Fix `ZEN-1198`: isolate `FakeRunner` per test (or serialize only `FakeRunner` suites) and verify zero shared-singleton races under parallel execution.
- Run all unit test targets with parallel Swift Testing enabled (`--parallel`).
- **Done when:** All unit test targets run in parallel with zero flakes across 10 runs and finish in under 30 s total on CI.

#### T8. Collapse CI from 3 shards to Fast Unit + Integration (or single Build & Test job)
- Measure wall-clock time on the same commit for 1 combined `Build & Test` job vs 2 jobs (Unit + Integration), 3 runs each.
- Keep the faster layout, delete unused shard machinery if collapsing to 1 job, and update branch protection required check names and `bin/wait-ci`.
- **Done when:** CI wall-clock time is under 4 minutes on typical code PRs, `vendor/zen-server` bumps build once instead of 3 times, and 5 consecutive runs on `main` pass.

### Phase 4: Permanent anti-regrowth guardrails

#### T9. Enforce test boundaries, `ForTesting` ban, suite time budgets, and updated `AGENTS.md`
- Add SwiftLint rules banning `WindowController(`, `WindowTestCase`, `NSWindow(`, `WKWebView`, `GhosttySurface(`, `TestServer`, and `waitUntil(` in unit test targets (excluding only `Tests/IntegrationTests/`).
- Add `for_testing_hook` rule on `Sources/` with baseline for surviving hooks only.
- Update `bin/lint` to reject inline `swiftlint:disable` comments on test-boundary rules.
- Update `bin/check-test-times` to enforce static ceilings (unit: 0.5 s/test, 30 s total; integration: 5 s/test, 90 s total).
- Update `AGENTS.md` and `docs/CONTRIBUTING.md` to drop the window-test mandate and codify the new testing contract, and publish a per-PR timing summary in `GITHUB_STEP_SUMMARY`.
- **Done when:** A test PR adding a `WindowController(` or `ForTesting` hook or inline disable fails `bin/lint`; a 1 s unit test fails `bin/check-test-times`; `AGENTS.md` and `docs/CONTRIBUTING.md` agree; `specs/ci-and-test-overhaul.md` and `.html` are folded into `docs/architecture.md` and deleted.
