# Contributing

## Setup

```sh
git clone https://github.com/praxis-labs-io/zen-term.git && cd zen-term
xcodebuild -downloadComponent MetalToolchain
bin/build-ghosttykit
brew install mise
bin/build-zenterm-core
bin/build-zenterm-server
bin/run
```

`bin/build-ghosttykit` inits the `vendor/ghostty` and `vendor/zen-server`
submodules, fetches a Zig toolchain, and builds `GhosttyKit.xcframework` plus
libghostty's runtime resources. It applies the ghostty patches ZenTerm carries in
`patches/` and zen-server's `kitty-upload.patch` for the build and takes them back
off after, and stops if one no longer applies to the pin. It takes a few minutes and
reruns only when the ghostty pin, the zen-server pin, a patch,
`bin/lib/ghostty-patches.sh`, or the script changes. `bin/run` and `bin/check` stop and tell you when one of those
changed since your last build. Its outputs are gitignored and per-machine, so a fresh git
worktree needs `Frameworks/GhosttyKit.xcframework` and
`apps/macos/Sources/TerminalKit/Resources/ghostty-resources` symlinked in from the main
checkout or the build fails.

`bin/build-zenterm-core` builds the shared Rust crate in `core/crates/zenterm-core`
into `Frameworks/ZenTermCoreFFI.xcframework` and generates its UniFFI Swift bindings
under `core/ZenTermCore/Sources/ZenTermCore/zenterm_core.swift`, using the Rust pinned
in `mise.toml`. `bin/run` and `bin/check` stop when those outputs are missing or stale.
A fresh worktree needs `Frameworks/ZenTermCoreFFI.xcframework` and
`core/ZenTermCore/Sources/ZenTermCore/zenterm_core.swift` symlinked or copied in from
the main checkout, or its own `bin/build-zenterm-core` run.

`bin/build-zenterm-server` inits the `vendor/zen-server` submodule and builds
`Server/ZenTerm Server.app` from it, plus a static Linux server for aarch64 and
x86_64 in `Server/linux`, with the Rust, its musl targets and the Zig that
`mise.toml` names. mise installs those under its own folder, and nothing installs
globally. Run `bin/build-ghosttykit` first: the Linux payloads take ghostty's
terminfo and shell integration from its build. The script stops when zen-server's
ghostty pin differs from the app's, and applies the patches in `patches/` to the
server's ghostty. zen-server's own build adds `kitty-upload.patch`. `bin/run` and `bin/check` stop when the server or a payload is
missing or one of its inputs changed: the zen-server pin, the ghostty pin,
`mise.toml`, a patch, `bin/lib/ghostty-patches.sh`, `bin/build-ghosttykit`, or the
script. A fresh worktree needs
`Server` copied or symlinked in from the main checkout, or its own build.

You need Xcode 26 or later. The manifest declares `swift-tools-version: 6.2`, so
an older toolchain refuses to resolve it, and the Metal compiler is not in the
Command Line Tools alone. CI builds and tests macOS with Xcode 27.0, and that is
the toolchain whose results count: `swift format` ships with it, so another
version can format the same file differently.

The Mac app has no Xcode project. Open `Package.swift` if you want a debugger or
Instruments; everything else is the terminal.

## The gate

`bin/check` runs the macOS gate. It needs Node.js 22 or newer on PATH for the script tests.
The CI Lint job runs `bin/lint` and the script tests. A pull request needs the
`Unit Tests`, `Integration Tests`, `Lint`, `Linux zen`, `Linux app`,
`zenterm-core (Linux)`, `Bridge` and `iPhone app` checks. `Linux app` runs when a
change touches `apps/linux`, `core`, its build inputs or a file of `apps/macos` or `cli` it compiles in or tests
against, and is skipped otherwise. `bin/ci-changes` lists the paths. A skipped check counts as passed. `Bridge` runs the bridge's tests and
`iPhone app` builds the app when a change touches `bridge/`, `apps/ios` or a file of the
Mac app's they read. `Bridge` also runs for `bin/phone-bridge`, `bin/lib/phone-bridge.mjs` and
`bin/tests/phone-bridge.mjs`. Both are skipped otherwise. `Integration Tests Median` runs on `main` only and is not required.
Pull requests that change only docs, `planning/`,
skills, `apps/linux`, `apps/ios` or `bridge/` satisfy the `Unit Tests` and `Integration Tests` checks with skip steps
on Ubuntu. Changes under `docs/config/` run the macOS builds and tests because
`ReferenceConfigTests` reads those files. The two test jobs run on separate
macOS runners. Each builds and runs its suite serially with
`bin/ci-test --unit` or `bin/ci-test --integration`. The integration runner
prepares ZenTerm Server and Homebrew bash. You can run unit tests locally with
`swift test --parallel --skip '^IntegrationTests\.'`. Each job summary reports
wall time. The script samples a
test still running past the time limit,
samples and stops a test that prints nothing for 3 minutes, records the machine's busiest
processes beside each of those samples, and names the test a crashed
test process was running, with its crash report in the test-log artifact. CI
turns off XCTest's in-process symbolication, so a test
that fails there by throwing reports `<unknown>:0`; run it locally for its line. Both fail on any compiler warning from the `Sources` or `Tests` of `apps/macos` and `cli`, including one an
incremental build does not print again. Both enforce the test limits below.

The Linux zen CI job compiles static aarch64 and x86_64 binaries on pushes to main
and on ready pull requests that change the package, the Linux build inputs or a
target that `zen` depends on. It reads the target dependencies from `Package.swift`.
With the pinned swift.org toolchain, the static Linux SDK and `mise` installed, run
`bin/linux-zen compile` to run the same build locally. It builds `zenterm-core` for both
musl targets and links it into each `zen`.

| Command | Does |
| --- | --- |
| `bin/check` | `bin/lint`, script tests, then build, `bin/check-warnings`, test and `bin/check-test-times` |
| `bin/lint` | `swift format lint --strict` and `swiftlint --strict` over the `Sources` and `Tests` of `apps/macos` and `cli`, or over the files you name. Without files it also fails a branch that makes a type in `bin/oversized-types.txt` longer than on its merge base with `origin/main`: move code out of the type first. It also fails a listed type that has dropped to the file's threshold: delete its line. It also checks `apps/macos/Tests/IntegrationTests/` against `bin/integration-test-counts.txt`, failing when a file adds a test, drops below its listed count, or is unlisted while declaring tests. It also runs `bin/check-rule-ownership`, which holds each shared rule to its row in `core/ownership.json`, and `bin/check-path-lists`, which fails when a path that CI's filter, the pre-commit hook or `.swiftlint.yml` names matches no file, or when the Linux app's code names a file outside `apps/linux` and `core` that the filter's `linux_app` list does not. It also greps `docs/`, `planning/` and `README.md` for the copy rules |
| `bin/lint --fix` | applies the formatter and linter fixes, then tells you to re-run |
| `bin/lint --prune <rule>` | drops the entries you fixed from that rule's baseline |
| `bin/lint --move <old> <new>` | keeps a moved file's or folder's baseline entries |
| `bin/check-warnings` | fails on any compiler warning, and names its file and line. Run it after `swift build --build-tests` |
| `bin/check-test-times <log>` | checks durations in a `swift test --no-parallel` log. Pass `--unit` or `--integration` before the log path to apply tier limits |
| `bin/check-integration-test-median` | reads the integration tier's summed duration from the last 10 runs on `main` and fails when their median passes 135 s, or when it cannot read 10. Needs `gh`, signed in |
| `bin/run` | build and launch |
| `swift test` | tests alone. `bin/check` and CI also set `SWIFT_TESTING_XCTEST_INTEROP_MODE=complete`, which fails a Swift Testing test on an XCTest assertion |
| `bin/package-app` | a "ZenTerm Dev.app" in `~/Applications`, signed with your Apple Development identity or ad hoc. It builds the Linux `zen` too, so it needs the pinned swift.org toolchain and static Linux SDK |
| `bin/red-proof <filter> [paths]` | proves a test can fail: puts back the merge base's copy of the changed files in `apps/macos/Sources` and `cli/Sources`, or the paths named, builds, and fails unless the filter fails. Commit first |
| `bin/wait-ci [pr [sha]]` | waits until the pull request's head is the commit named, or your `HEAD` when you name no pull request, then on its required checks. Exits 0 on green or merged, 1 on a failed check, a draft or no CI run, 2 on a conflict |

Green means lint, build, no compiler warnings, passing tests and passing time limits. Lint fails CI on its own. `bin/lint` runs the
SwiftLint version `mise.lint.toml` pins, and installs it on first use.

Every SwiftLint rule is an error, and its message says why. The violations older than a
rule sit in `.swiftlint/baseline/<rule>.json`, one file per rule. A new violation fails:
fix it, or disable it at its line with a one-line why
(`// swiftlint:disable:next <rule> - <why>`). Nothing adds a baseline entry. Editing a
baselined line reports it again, so touching it means fixing it. Fixing one leaves its
entry stale, which also fails until you run `bin/lint --prune <rule>`. After moving or
renaming a file, run `bin/lint --move <old path> <new path>`.

`bin/run` and `bin/check` point git at `.githooks`, unless you set
`core.hooksPath` yourself. Its pre-commit hook runs `bin/check-rule-ownership` when files under `apps/linux/`,
`apps/ios/`, `bridge/`, `core/`, `apps/macos/Sources/` or `cli/Sources/` are staged, and `bin/lint` on the staged Swift files of
`apps/macos` and `cli`.

Stop a `bin/run` build by its exact binary: `pgrep -f '\.build/.*/ZenTerm$'`, and
check it matched one process before you kill it. A looser pattern like
`Products/Debug/ZenTerm` also matches `ZenTermTests.xctest`, so it kills any test
run in progress, in any worktree. An agent's Bash call that does this, or runs
`git commit --no-verify`, is refused by `.claude/hooks/refuse-loose-bash.py`. So is
an agent's `swift build`, `test` or `run` without `--jobs`: pass
`--jobs "${SWIFT_BUILD_JOBS:-4}"`, as `bin/run` does.

Releases are cut by maintainers. `bin/release` needs signing, notarization, and
update-signing credentials, so it stops at its preflight anywhere else.
`bin/package-app` is the local build to hand someone.

## Layout

```
apps/macos/        the Mac app
  Sources/
    TerminalKit/   the TerminalSurface seam and the libghostty backend
    PageKit/       the web page seam and the WebKit backend
    ZenTerm/       the chrome: panes, tabs, drawers, floats, settings, themes
    ZenTermMain/   the app's executable, which starts the chrome
    PaneKit/       the pane tree and spatial navigation
    TabKit/        the tab list
  Tests/           their tests, and ServerKitTests, which also tests TerminalKit
  icon/            the app icon, the DMG background and the scripts that draw them
apps/linux/        the Linux app, a Cargo workspace
apps/ios/          the iPhone app, an Xcode project with its own README
cli/               zen, and the Swift it shares with the Mac app
  Sources/
    zen/           the control CLI
    AgentSetup/    the zen skills, agent integrations and their installers
    ControlProtocol/  the control socket's wire types
    LayoutKit/     the layout document's schema
    ServerKit/     the zen-server client and the pane launch script
    WorktreeKit/   git, worktrees and their carry
    AppLog/        the logging facade
    Digests/       SHA-256 on macOS and Linux
  Tests/           their tests, and ZenTermCoreTests, which tests core's Swift bindings
core/              the Rust crate the apps share, and its Swift bindings
bridge/            what the phone apps connect to, a Node.js program with its own README
bin/               every build, check and release script
docs/              how ZenTerm works and is used
planning/          specs, ideas, product decisions and dated reports
```

`Package.swift` stays at the root and names each target's folder.

## Boundaries

Four rules the codebase will not bend on. Each has a failure behind it.

**The seam.** `TerminalKit` is the only source target that imports `GhosttyKit`, and its tests also do.
`ZenTerm` must not import it. `TerminalKit` uses `internal import GhosttyKit`, so no public
`TerminalKit` API can expose a ghostty type. The package graph does not stop another target
from importing it; the `ghostty_below_seam` lint rule does. `ghostty_names_above_seam` keeps
libghostty's `GHOSTTY_` and `ghostty_` names out of the chrome too. `PageKit` is the only source
target that imports `WebKit`, and the `webkit_below_seam` lint rule holds it there. Anything only one terminal backend can
do stays below the seam. The protocol grows to hold what the chrome needs from
*any* terminal, not what libghostty happens to offer.

**The design system.** The chrome never hardcodes a color: everything resolves from
`Theme.current`, or it ignores a bring-your-own theme and washes out on a light one.
Fonts, sizes, radii, shadows and durations come from named tokens. `bin/lint` rejects a
hardcoded color and most literals. [`core/docs/design-system.md`](../core/docs/design-system.md) has the roles, the tokens and
the rules for using them.

**One copy of each shared rule.** A rule both apps need, such as an order, a name or a
refusal, lives once in `core/crates/zenterm-core`, and each app draws its own view over it.
The Linux app gets no rule of its own: a new one goes in `zenterm-core`, ported from the
Mac's Swift where the Mac has it. `core/ownership.json` says where each rule belongs, and
`bin/check-rule-ownership` fails a Linux file that holds rules and no row, or a file
waiting on a move that grows. The bridge decides for the iPhone app, which only draws, so the check
also fails a new iPhone file that draws nothing, and a bridge or iPhone file that grows while it
holds a copy of a shared rule.

**Never block the main thread.** No synchronous subprocess, no filesystem walk, no
blocking I/O on the main queue. The chrome is the product and a stalled main
thread is a beachball. Work off-main, hop back to main for the UI update.

[`apps/macos/docs/`](../apps/macos/docs) explains each area of the Mac app: terminals, layout, pages,
keys and config, agents, and the server.
[`apps/macos/docs/swift-conventions.md`](../apps/macos/docs/swift-conventions.md) is the AppKit traps past what
a linter catches: read it before touching window sizing, event routing, layers
or config live-apply. [`testing.md`](../apps/macos/docs/testing.md) has the ones that bite in tests.

## Tests

Test what can be silently dead. Show the rest.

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

**The event has to be real too.** AppKit puts `.function` and `.numericPad` on
every arrow `keyDown`, so a synthesized `modifierFlags: .option` is a keystroke
macOS never sends. Match modifiers against `[.command, .shift, .option,
.control]`.

**Prove a new test can fail.** Reinstate the bug and watch it go red. A test
written against working code can assert the wrong thing and pass for the wrong
reason.

**Every Swift Testing suite is declared `@Suite(.leakChecked)`.** The trait fails a
test that leaves a surface or a child process behind, and `bin/lint` fails a suite
without it.

**Layout, placement, motion, color, hover state and tooltips are not a test's
job.** They go in the manual check list a pull request carries. One exception is a
budget the eye cannot check, like copy measured against a fixed wrap column. A
tooltip's text that names a shortcut read from the keymap is tested too, because a
hardcoded shortcut only shows after a rebind. Read the text directly, never by
hovering.

Tests must not touch real OS state: snapshot and restore `NSPasteboard.general`, and
isolate config with `@Suite(.leakChecked, .scopedAppConfig)` in `ZenTermTests` (or
snapshot and restore `AppConfig.state.general`).

## Issues and pull requests

**File issues here**, on this repo. The maintainer's planning board is Linear and
it is private, so a `ZEN-` reference in a commit message is a maintainer's
bookkeeping, not something you need or can see. Nothing is gated behind it.

**Help → Report an Issue** inside the app fills in your version, macOS build, and
a system report. It is the fastest way to file a bug that someone can act on.

For a pull request:

- One branch, one pull request, one subject.
- If it fixes an issue, write `Closes #123` in its description so merging closes the
  issue.
- `bin/check` green before you open it. Open it as a draft and mark it ready when
  you are done, so CI runs once rather than on every push.
- Tests belong in the same commit as the behavior they verify.
- Keep implementation, cleanup, and unrelated refactors in separate commits.
- Comments come in three kinds only: a one-line file purpose when the file name doesn't
  say it, a contract doc on a `public` name in a library target (one sentence by
  default, 3 lines at most), and a one-line why on a declaration when the code can't
  show the reason. None inside a function body, and none in `ZenTerm` or tests beyond
  the file purpose and the why.
- `bin/lint` rejects a `TODO`-style marker. Fix it, or say in the pull request what
  you left and why.

## Copy

Any word a person outside the project reads follows these rules: in-app strings, the
config reference, the README, release notes.

`bin/lint` rejects an em dash, a hype word and a confirmation that asks whether the person
is sure, in a Swift string and in `docs/`, `planning/` and the README. The rules it cannot check: no
adverbs. A confirmation states the consequence. Buttons, titles, headings, menu items,
palette commands and state words take Title Case; messages, field captions, tooltips and placeholders take
sentence case. Copy never hardcodes a rebindable shortcut: read it from the keymap.

## Reference docs describe today

The reference docs, the files directly in `docs/` and in `docs/config/`, describe what is
true right now. If your change makes one wrong, the change fixes it. They hold only what is
load-bearing now: no history, rejected designs, or measurements. The why of a change goes in
the pull request.

Nothing in `planning/` describes the app today. `planning/specs/` holds plans for work in
flight, `planning/ideas/` holds concepts with nothing scheduled, `planning/product/` holds product
direction, and `planning/research/` and `planning/evals/` hold dated reports.

| You changed | Read |
| --- | --- |
| a config key or default | `docs/config/config` |
| a keyboard shortcut | `docs/config/config` |
| how an area of the Mac app works | its file in `apps/macos/docs/` |
| how an area of the Linux app works | its file in `apps/linux/docs/` |
| worktrees or commands on a machine | `cli/docs/worktrees.md` |
| files kept in `~/.zenterm` | `core/docs/storage.md` |
| an AppKit trap you hit | `apps/macos/docs/swift-conventions.md`, add to it |
| a dependency or bundled resource | `apps/macos/docs/third-party-notices.md` |
| a `zen` command or a control socket reply | `docs/control-protocol.md` |

## Agents

The root `AGENTS.md` holds the instructions for agents working in this repository.
It takes precedence wherever it overlaps with this guide.
