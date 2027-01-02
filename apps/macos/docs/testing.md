# Testing

What to test on the Mac, what to show a person instead, and the traps in testing AppKit.

## What to test, and what to show

**Test what can break while it looks fine. Show the rest.** Anything you would catch by looking at the screen goes in a runbook for a person: layout, motion, color, hover and tooltips. Two things stay tested, because the eye misses them: text measured against a fixed wrap width, and a tooltip that names a shortcut from the keymap. Read a tooltip's text directly, never by hovering.

- **Unit tests cover pure logic,** with injected dependencies and clocks. Windows, WebKit, terminals and servers go in `IntegrationTests`.
- **Add an integration test only when the work item asks for it.** One or two per outside contract is enough.
- **Pass what a type needs to its initializer.** Production code has no test-only names.
- **Prove a new test can fail.** `bin/red-proof <filter>` puts the old code back and fails unless the test does.
- **Use events macOS really sends.** Every arrow key carries `.function` and `.numericPad`, so build key events with `TypedKey`.
- **A test that throws in CI reports `<unknown>:0`.** Run it locally for its line.
- **Hand a runbook over in chat, never in a file.** A new shortcut always gets a line in it.

| Limit | Unit | Integration |
| --- | --- | --- |
| One test | 5 s | 10 s |
| The sum of a run | 90 s | 180 s |

The median of the last 10 runs on `main` has its own limit of 135 s for the integration tests. Past it, cut or speed up tests.

## Traps in testing AppKit

**A window test owns its state.** It sets the pointer (`PointerRest.pointerLocation`), key window
and focus it needs, and never relies on what an earlier test left. It must pass alone and in any
order.

**Drive product delays through an injected clock.** An injected `MainClock` lets the
test pass a `ManualClock`, which moves on `clock.advance(by:)`. A check that nothing more
happens runs after `drainMainQueue()`, which lands what is already queued on main.

**WebKit reports a DOM scroll before it records the scroll in history.** A session-restore test waits for
`PageSurface.sessionState` to change after `scrollTo()` before saving it. WebKit applies its history offset between the `load`
event and the end of the navigation, over any scroll the page made by then, unless the page set
`history.scrollRestoration` to `manual`. So `PageReloadScroll` places the page again once the navigation finishes.

**A page test that loads a `file://` URL can block the main thread for 5 seconds,** because macOS's sandbox
service sometimes doesn't answer WebKit's request to read the file. An `http` load makes no such request. Load a new
test's page over `http`, unless it checks something only a file page has, and give its load more than 5 seconds.

**Synthetic mouse events are not hit-tested in an off-screen window.** Drive the control's
`mouseDown` / `mouseUp` with real `NSEvent`s and leave click routing to the runbook.

**The close command never reaches `closePane`.** ⌘W closes a terminal pane or drawer through
`removePane(_:in:by:)` (and falls back to `closeFocused()` when no terminal token is focused);
`closePane(_:)` belongs to `surfaceDidExit`. A test driving the command proves nothing about a shell
exiting on its own, and reads as though it does.

**A double standing in for a responder path has to model the path not running.** `RecordingSurface.focus()`
calls `makeFirstResponder`, which reaches `becomeFirstResponder`, and so the surface's own focus report,
only when the view is in a window, is not already first responder, and the call succeeds. Recording that
report unconditionally invents a push production never makes; recording nothing hides the one it does.

**A synthesized `keyDown` commits text from the keyCode and layout, not `characters`, and only when
`NSApp.currentEvent` is set.** `currentEvent` stays the last dequeued event until the next one, so it
leaks between cases. `WindowTestCase` replaces it with a neutral event in teardown (`resetCurrentEvent()`);
any other test that dequeues an event calls it too. A key test still must hold with or without a current
event: use a key that types nothing (Escape, or an arrow with its real flags).
Code reading `currentEvent` for modifiers needs the event pinned first, and only an XCTest test can pin
it: `NSApp.nextEvent` inside a Swift Testing test ends the test process with exit code 0 and no failure, as does
opening an `NSMenu` there, even an empty one. Call `willOpenMenu` with a menu the test builds.
Below the window, call `activate(index:modifiers:)` with the modifiers: `PaletteOverlay`'s Return handler is
what reads `currentEvent`, and no `activate` reads modifiers today.

**A run-loop wait also lands work dispatched from the block it waited on.** Assert pre-async state
before anything turns the run loop, usually by building the view without mounting it.

**A test window is never key, so pin key status with an `isKeyWindow` override.**

**Use Swift Testing for new tests.** An integration test can await a server or process event
with the async `waitUntil` in `ZenTermTestSupport`. A run-loop spin inside a
Swift Testing test runs no `DispatchQueue.main.async` work, so the XCTest `waitUntil` never sees its
condition hold there. `bin/check` and CI set `SWIFT_TESTING_XCTEST_INTEROP_MODE=complete`, so an XCTest
assertion in a Swift Testing test fails it. A bare `swift test` leaves the mode off, and that assertion
records a warning and passes. An async XCTest test awaits the XCTestCase `waitUntil` that takes a
description first: it runs the same loop and fails the test with `XCTFail`.

**Every Swift Testing suite is declared `@Suite(.leakChecked)`, and `bin/lint` fails one that is not.**
The trait fails a test that leaves behind a surface it made, a shell one of its surfaces started, or a
process it launched. It names the test by a task-local, then by an `os_activity` id, which libdispatch
carries across a `DispatchQueue` hop. Neither reaches `Task.detached`, a `Thread`, a `Timer`, a
`DispatchSource` handler or a `Process.terminationHandler`: what is made there is blamed on every test
running then, once the last of them ends. A surface or a process a test makes after it ended fails the
run too. `TerminalKit`'s `SurfaceRegistry`, which only a debug build has, holds each surface weakly.
The lint rule passes a file once it holds one `@Suite`, so a second suite in a file declares its own.

**Fixtures every test target can use live in `ZenTermTestSupport`.** It depends on `TerminalKit` and
`TestProcessDefaults` only, and has no `@testable import`: `swift build -c release` compiles every non-test target, and a module
built for release refuses one. A fixture that reads an internal name stays in its test target.

**A test that needs a window and no `WindowController` takes one from `withBareWindow`.** It closes the
window when its scope ends.

**A Swift Testing suite of live surfaces subclasses `SurfaceHostSuite`.** It mounts each surface in one
window that is never ordered in, then terminates the surfaces and closes the window in its isolated
`deinit`. `ServedSurfaceSuite` builds on it for zen-server terminals.

**A failed `#expect` or `#require` reflects every value it names, and a live surface crashes that.**
`GhosttyHostView` holds an `NSCursor` that AppKit leaves null in a test process, so a failure that names a
surface, its view, its grid or its external IO ends the whole run. Read the value into a local first, and
check a start with `SurfaceHostSuite.requireStarted`.

**`#expect` finds a `CGFloat` and a `Double` unequal when their values match.** An expression such as
`0.2 * 1.15` is a `Double` there. Put the expected value in a local typed `CGFloat`.

**Drain with `drainMainQueue()`.** It fulfills from `OperationQueue.main`, so it also waits out a
`queue: .main` observer, which is an `OperationQueue.main` operation.

**Test windows never animate ordering in or out.** A titled window's order animation holds a GCD worker
until the display draws, so with the display asleep a run exhausts the worker pool and every queue stalls.
`TestProcessDefaults` turns `NSAutomaticWindowAnimationsEnabled` off at load in each test bundle that links
`ZenTermTestSupport`: `ZenTermTests`, `TerminalKitTests` and `ServerKitTests`. A new target that shows a
window depends on `ZenTermTestSupport`.

**A weak reference to an AppKit view clears when the autorelease pool drains.** Wrap open and close in
`autoreleasepool` when testing for a leak.

**`kill(pid, 0)` succeeds on a zombie.** Where a zombie could answer, assert on elapsed time.

**Tests must not mutate or read real OS and user state.** Snapshot and restore `NSPasteboard.general`,
inject pasteboards (`ScrollModeController.yankPasteboard`) and panel presenters, pin
`AppConfig.state.config = .builtIn`, and create path fixtures. In `ZenTermTests`, declare the suite
`@Suite(.leakChecked, .scopedAppConfig)` to pin the config. An unpinned config read
fails in a different suite, often only on one machine. When a change makes a type newly read
`GeneralConfig.current`, grep every suite that constructs it. Check an intermittent failure against
the base branch before blaming the change.

**A test that means "the user is here" has to pin `isPresent`.** `isOnScreen` asks about layout;
`isSeen` asks about layout and `WindowController.isPresent`, which is `NSApp.isActive && isKeyWindow`
and so is false in a test process. A suite that never pins it is describing a window nobody is in, so a
test named for the active tab is testing something else and passes whatever the window does. Pin
`WindowController.isPresent = { _ in true }` in the suite's setUp,
restore it in its tearDown, and override it inside the test for the window you are meant to be away
from.

**`needsDisplay` cannot tell you a redraw was requested.** It reads true on a never-drawn view. Route
the request through a counting method (`ScrollCursorView.redraw()`) and assert the count.

**A hidden view drops a redisplay request.** Unhide first, then mark: `stripsMoved()` re-reads the
background (unhiding the ring) before marking it.

**A redraw keyed off an `Equatable` view-state misses anything the state cannot see.** A font step
changes cell size without changing the state. Mark dirty unconditionally when derived geometry is not
stored.

**Window wiring suites use `WindowTestCase` in `IntegrationTests/WindowWiring`.** XCTest leaves
AppKit windows open across the run. Its sweep hangs off `tearDownWithError` after `super`, because XCTest runs
`tearDown` before `tearDownWithError` and most suites clean up in the latter; every subclass calls
`super.tearDownWithError()` last. It closes rather than orders out, because `windowWillClose` drives
teardown and orphaned shells otherwise outlive the process. It clears `isReleasedWhenClosed` before
closing: removing that segfaults the suite, since `WindowController` holds its window strongly.

**A test that runs zen-server makes its session with `TestServerRoot`, and closes every
connection before it stops the server.** zen-server detaches its core through launchd, so a core
outlives the test process, and a connection still open when the server stops starts a new one.
`TestServerRoot.terminalServer()` and `connection()` make every `TerminalServer` and `ServerConnection` its
`end()` closes. A Swift Testing suite takes its root from the `.testServer` trait, read as
`TestServerRoot.current`, which ends it after each test and records an issue when it does not stop. Its
clients come from the root, because a suite's `isolated deinit` can run after the trait has ended it. Each root's
`owner` file names its test process and server binary, and the first root a run makes sweeps the
roots of dead owners, so a cancelled run is cleaned up by the next one. A server shell inherits the test
process's environment, so a suite that runs zsh points `ZDOTDIR` at a folder of its own, or
the shell reads the developer's `.zshrc`.

**`mountAndStart()` does not order the window in, so it forces layout itself.** AppKit runs no
automatic layout for a window never ordered in; views keep zero bounds and `split` refuses on
`PaneFloor`. Suites testing key routing order the window in explicitly. To count leaked windows by hand, use
`CGWindowListCopyWindowInfo`, not the accessibility API, which cannot see xctest's windows.

**When the suite hangs, `sample <pid>` names the spinning function.** The processes are named
`swift-test`, and concurrent `swift test` runs deadlock on the SwiftPM lock.

**An exhaustive switch does not cover the data table beside it.** A hand-ordered list keyed off an enum
can silently omit a case. Pair it with a switch the table is measured against (`CommandId::surfaces` in
`zenterm-core` and `CommandCatalogTests`): ordering belongs in the array, membership in the switch.

**A live surface is born at a default size, so settle it before a test prints or measures.** It
takes its view's size a main-queue turn after mounting, which rewraps what printed and moves row
indices, columns and `viewportTop`. A 1x CI display races differently from a 2x laptop. Wait for
the grid to match the view size. Use `RecordingSurface` for tests that can run without ghostty.

**libghostty sends no scrollbar report for a surface whose window it treats as occluded.** A test
window behind other windows on a laptop gets none, while CI's visible window does, so behavior driven
by `scrollPositionDidChange` passes locally and fails on CI. Drive it with reports into a
`RecordingSurface`.

**When a test's premise expires, invert it rather than deleting it.** `BackendShadowTests` and
`BackendShadowSweepTests` assert an empty freed set against a live backend, with a liveness canary so
empty cannot mean a dead probe.

## Exercising agents in a running build

**libghostty sends no desktop notification for a pane that is focused in the frontmost window.**
Typing `printf '\033]777;notify;claude;needs you\a'` into the pane you are watching produces nothing:
no agent row, no toast, no attention anywhere. It reads as the feature being dead. Arm it and leave
before it fires, `(sleep 20; printf '\033]777;notify;claude;needs you\a') &`, with a delay long enough
to survive the rest of the setup.

**Entering a window answers whatever pane is focused there.** `windowDidBecomeKey` runs
`answerFocusedAgent`, so returning to arm a second agent clears the first. A setup with more than one
waiting agent is armed in a single visit, and the window left alone until every timer has fired.

**OSC 9;4 adds no agent, and a one-shot report does not leave one working.** Progress only moves an
agent the roster already lists, so name one first. `trackAgentExits` polls `isBusy` and
drops the row on the next poll. Keep the shell busy for as long as the row is needed:
`printf '\033]0;✳ Claude Code\a\033]9;4;3;0\a'; sleep 120`.
