---
name: audit-tests
description: >-
  Audit ZenTerm's testing rules, SwiftLint baselines, CI timing budgets, flakes, and open
  CI tickets across recent commits on main. Use when the user asks to check tests, review
  testing and CI after merged work, check for test leaks or slowdowns, or audit CI flakes.
---

# Audit tests

Run a repeatable, evidence-backed audit of ZenTerm's test suite and CI health across a batch of merged commits. Start read-only; only make fixes after the user agrees on which items are worth acting on.

## Step 1: Pick the anchor commit and fetch

Fetch `origin` so `origin/main` is current:

```sh
git fetch origin --prune
```

Pick the baseline commit `<since>`:
- If the user named a commit, PR, or date, use that.
- Otherwise pick the last test/CI cleanup merge on `origin/main`, or `origin/main~30` when none is recent.

## Step 2: Run the audit script

Run [audit-tests.py](./scripts/audit-tests.py) against `origin/main`. It checks git diffs, SwiftLint baselines, integration test counts, boundary patterns, recent CI runs, `check-test-times` summaries, the integration tier's median from `bin/check-integration-test-median`, slowest suites, and deltas against a baseline CI run.

```sh
python3 .claude/skills/audit-tests/scripts/audit-tests.py --since <since> --ci
```

Useful flags:
- `--repo <path>` defaults to the current git top-level.
- `--since <commit-or-date>` accepts a commit SHA, ref, or date (`2026-12-24`, resolved on `--head`).
- `--ci-runs <n>` inspects the last `n` completed `main` runs in the window for `Unit Tests` and `Integration Tests` sums (default `6`).
- `--baseline-run <run-id>` diffs the latest passing `Unit Tests` suite times against a specific earlier CI run ID.
- `--no-ci` runs the git-only audit offline without calling `gh`.

## Step 3: Check failed or retried CI runs and Linear

For every failed or retried (`attempt > 1`) run reported by the script:

1. Inspect each failing attempt with `gh run view <run-id> --attempt <n> --log-failed` (checking attempts `1..attempt` when `attempt > 1`, not only attempt 1).
2. Classify each failure:
   - **Pre-merge PR defect:** a real compile, lint, or assertion failure in code the PR touched, fixed before merge. Note and move on.
   - **Budget breach:** `summed test durations: X s exceeds the 90 s limit` (or `180 s`), or a per-test limit breach (`tests over the ... limit`). Compare per-suite times against a clean run to separate noisy-runner slowdown from genuine suite growth.
   - **Integration tier growth:** `median Integration Tests sum of 10 runs on main: X s exceeds the 135 s limit`, from the `Integration Tests Median` job. Half of the runs took longer than the limit, so look for added or slower tests, not for a slow machine.
   - **Genuine flake:** an intermittent failure (for example, failed on one attempt and passed on another with no code change). Read the surrounding test durations in the same job log before concluding "slow runner". If surrounding tests were fast, inspect the test and production code for a race (async ordering, shell hook order, `cfprefsd`, `WKWebView`, socket framing).
   - **Repeatable regression or unknown:** if an unchanged test fails consistently across runs, treat it as a repeatable bug rather than a flake; if logs do not establish the cause, mark it **unknown**.
3. Check open Linear issues under the `CI` label (via `linear-zen-term` MCP). Confirm every genuine flake has an issue or comment naming the PR, run ID, test name, and failing line.

## Step 4: Inspect suspicious additions and top bottlenecks

Read the actual code before reporting an issue:

- For any new file in `apps/macos/Tests/IntegrationTests/`, verify its scope is justified and it stays minimal (1 to 2 smoke tests per external contract).
- For any added `NSWindow`, `Process()`, `waitUntil`, `ForTesting`, `RunLoop.run`, `Task.sleep`, `asyncAfter`, or missing `@Suite(.leakChecked)` in `apps/macos/Tests/` or `cli/Tests/`, read the file to verify whether it violates `apps/macos/docs/testing.md` or has a documented constraint (such as `HeldReturnInFieldTests`).
- For the top 5 slowest unit suites or biggest deltas, check for recurring patterns we have trimmed before:
  - Real-time sleeps or tight `waitUntil` polling in unit tests.
  - Subprocess launches (`Process()`) that belong in `bin/tests/*.mjs` or `IntegrationTests`.
  - Uncached bundled file or theme parsing inside loops.
  - Duplicate view, overlay, or bubble construction in test setup.
  - Disk or `cfprefsd` I/O where an in-memory double fits.

## Step 5: Report and propose next steps

Present a concise report with every claim labeled (**verified**, **measured**, **inferred**, **unknown**):

1. **Scope:** commit count, range `<since>..origin/main`, test files touched and added.
2. **Boundary and rule hygiene:** baseline entry deltas, integration test count deltas, new-test CI time total, and any rule regressions.
3. **CI runs and timing budgets:** `Unit Tests` and `Integration Tests` timed counts, longest single case, and summed range across recent runs against `90 s` and `180 s`, and the integration median against `135 s`.
4. **Flakes and open `CI` tickets:** every active flake and open `CI`-labeled Linear ticket, with root cause or diagnostic status.
5. **Items worth acting on:** 1 to 3 concrete, PR-sized fixes with expected impact, or one line saying nothing needs action.

## Fixing items if approved

- Never run `bin/check` as an agent. Run whole-tree `bin/lint`, `node --test` on `bin/tests/*.mjs` when touched, `swift build --build-tests --jobs 4`, `bin/check-warnings`, and targeted `--no-parallel` suites locally; let CI run the full gate.
- Work in a dedicated worktree on the ticket's verbatim `gitBranchName`.
- Never ship a speculative timeout bump. Reproduce a flake before fixing (or add diagnostic failure state when the cause is unknown), verify repeated clean runs after fixing, run `codex review --base origin/main`, and wait for CI with `bin/wait-ci`.
