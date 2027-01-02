# Architecture

How ZenTerm fits together today: structure and the constraints that shape the code. No
history, rejected designs, measurements or copy reasoning. Shortcuts live in `docs/config/config`.

## The seam (load-bearing)

`TerminalSurface` (`apps/macos/Sources/TerminalKit/TerminalSurface.swift`) is the
contract. A surface vends an `NSView`, a title, a cwd, a busy flag, its foreground program,
whether it has started, and the background its program last reported. It takes `start`, `focus`,
`terminate`, `paste`, `submit`, `copySelection`, `applyAppearance`, `setFontSize` and
`scroll`, reports its grid as `cellMetrics`, and reads its own screen back a row at a time (`text(viewportRow:)`,
wrapped rows split) or as its last lines, scrollback included (`text(lastLines:)`).

`grid` (`TerminalGrid`) reads the screen and scrollback as cells: rows with their wrap and
prompt flags, text between two `TerminalGridPoint`s, the cursor, the viewport's top row, the
top row of the screen showing (`screenTop`, which stays put while the viewport scrolls back),
whether that is the alternate screen (`showsAlternateScreen`), and the selection, which it can also set. A point's row counts from the oldest scrollback row, so it
renumbers when the scrollback drops rows: it is good for one read. Anything kept is a
`TerminalGridMark`, which follows its cell through output and reflow and reads `.gone` once the
scrollback drops it. `markPrimaryCursor` marks where the primary screen's output resumes after a
full-screen program exits.

Types that travel with it: `TerminalSurfaceConfig`, `TerminalSurfaceDelegate` (events
out, defaulted to no-ops), `TerminalTheme`, `TerminalBehavior`.

**The rule:** if only one backend can do a thing, it stays below the seam. The
protocol grows only to hold what the chrome needs from any terminal.

Contract details that are not decoration:

- **`setFontSize` is separate from `applyAppearance`.** Appearance travels as a whole
  theme through app-global config, which costs a write and parse per value. Size takes
  an absolute value, never a delta, so the chrome owns the number.
- **`setFocused` is not `focus()`.** Cursor focus follows the chrome's single-focus
  model, not the responder chain, which is unreliable while many panes reparent.
- **`foreground` is read on the terminal's own machine.** A served surface takes it from the
  server's `foreground` event: `name`, `argv`, `cwd`, `atShell` (the server's `shell`: its own
  shell in front, not a job or a `-c` wrapper) and `passwordInput`. Its `pid` may belong to
  another machine, so the chrome never reads a pid. libghostty drops an OSC 7 from another
  host, so a served surface whose shell never sent one takes the event's cwd, which the server
  polls every 500 ms. One whose shell sent one keeps OSC 7's path, symlinks unresolved. A direct
  surface reads its pty's foreground group on this Mac (`LocalForeground`) and keeps OSC 7.
  `interrupt()` asks the server (`terminal.interrupt`) or signals the direct pty's group.
- **`surfaceDidFailToStart` is delivered asynchronously**, never inside `start`, so a
  consumer has finished wiring the surface first.
- **`surface(_:wantsMenuAt:link:)` is a right-click the program left.** A program that tracks the
  mouse takes its right-click, and nothing is reported. ⇧ opens the menu over one that has not
  claimed Shift, and a ⌃-click opens it while no program tracks the mouse. The surface asks for
  focus first unless it has it. The link is a `TerminalLink`, whose `open(from:)` runs the checks a
  ⌘-click does.
- **`disposition(of:)` asks the backend what it would do with a chord.** It takes a
  `TerminalKey` (keyCode, modifiers, unshifted codepoint, typed text), not an
  `NSEvent`, because both callers ask about a chord nobody pressed. Both spellings
  travel because libghostty matches either. `ChordDisposition.mayClaim` means a
  conditional bind (runs only when the action does something); a probe cannot resolve
  it and must not round it up to `claims`.

### The backend's keymap

ZenTerm unbinds most of libghostty's keymap. `GhosttyUnboundChords` holds the
decision, and `GhosttyConfigWriter` emits one `keybind = <trigger>=unbind` line per
chord. What survives is `GhosttyUnboundChords.kept`: terminal encoding only (`⌘←/→`
to `^A/^E`, `⌥←/→` to word moves, `⌘⌫`, `⇧` arrow/Home/End/Page selection).

- `BackendShadowSweepTests` walks every typeable chord against a live surface and
  fails unless the surviving shadow is exactly `kept`. Re-run it on a ghostty pin bump.
- `BackendShadow` asks the same question at load time, because a user keybind can free
  a chord for the backend. `AppDelegate` runs it once a surface exists and
  `ConfigApplier` re-runs it when the keymap changes. It logs only.
- Its liveness canary (⌥←) catches a surface whose backend never started, where every
  chord reads `.ignores`. It must come from `kept`, or unbinding it reads as dead.

## Targets

```
GhosttyKit (binaryTarget: Frameworks/GhosttyKit.xcframework)
     ↑
TerminalKit          the only source target that imports GhosttyKit
     ↑
  PaneKit            imports no AppKit; TerminalKit, PageKit, and ZenTermCore for pane tree logic
     ↑
  ZenTerm            the chrome, a library (imports ZenTermCore for shared Rust core logic)
     ↑
  ZenTermMain        the app's executable, built as the product ZenTerm: calls AppLaunch.run()

  ZenTermCore        local SwiftPM package (`core/ZenTermCore`): UniFFI bindings over `core/crates/zenterm-core`, linking
                     `Frameworks/ZenTermCoreFFI.xcframework` on macOS and a musl `libzenterm_core.a` on Linux

  PageKit            WebKit + ControlProtocol + ZenTermCore: a web page in a pane, used by PaneKit and ZenTerm
  TabKit             tab order leaf used by ZenTerm, delegating tab-list operations to ZenTermCore
  AppLog             Foundation leaf used by TerminalKit and ZenTerm, writing to os.Logger where os exists
  Digests            Foundation leaf: SHA-256 with CryptoKit's output, used by ServerKit, AgentSetup and WorktreeKit
  ControlProtocol    Foundation + ZenTermCore: the control socket's wire types and the one-line rule for names, used by TerminalKit,
                     PageKit, ServerKit, LayoutKit, ZenTerm and zen
  ServerKit          Foundation + Digests + ZenTermCore: the zen-server client and the pane launch script, used by TerminalKit, ZenTerm and zen
  LayoutKit          Foundation + AppLog + ControlProtocol + ZenTermCore: the layout document's schema, used by ZenTerm and zen
  AgentSetup         Foundation + Digests: the zen skills, agent integrations and their installers, used by ZenTerm and zen
  WorktreeKit        Foundation + Digests + AppLog + ServerKit + ZenTermCore: git, worktrees, carry, commands on
                     a machine and the workspaces file, used by ZenTerm and zen
  zen                the control CLI: ControlProtocol + AgentSetup + ServerKit + LayoutKit + WorktreeKit + ZenTermCore + swift-argument-parser
```

**`zen` and every target it imports build for Linux too,** with the static Linux SDK, so a Linux
machine runs the same `zen`. They import no Apple-only module without a `#if canImport` guard:
`Digests` stands in for CryptoKit and `Mutex` for `OSAllocatedUnfairLock`. Only `bin/linux-zen`
compiles the Linux side, so a Mac build does not catch a break there. It builds `zenterm-core` as a
static library for each arch's musl target, generates the bindings from it, and links it into `zen`
through `core/ZenTermCore`'s `zenterm_coreFFI` system library, since an `.xcframework` links only on
Apple platforms. A shared rule has one implementation, in the core, on both systems.
The app bundles each Linux CLI as `Contents/Resources/linux/<arch>/zen.gz`, beside its
server and `ZenTerm_AgentSetup.bundle`. ZenTerm Server expands `zen.gz` on the Mac and
installs the executable beside `zenterm-server` on Linux.

`TerminalKit` uses `internal import GhosttyKit`, so no public `TerminalKit` API can expose a
ghostty type. The package graph does not stop another target from importing `GhosttyKit`; the
`ghostty_below_seam` lint rule does. `ghostty_names_above_seam` keeps libghostty's `GHOSTTY_`
variables and `ghostty_` calls out of `apps/macos/Sources/ZenTerm`. `webkit_below_seam` keeps `WebKit`
imports in `PageKit` the same way.
`GhosttySurface` is internal, so `TerminalSurfaceFactory.make()` is the one place the chrome asks for a terminal, and `SeamTests` proves the protocol is implementable with
no backend (`SpySurface`).

**GhosttyKit and its resources are gitignored and built per machine**
(`bin/build-ghosttykit`). A fresh worktree needs `Frameworks/GhosttyKit.xcframework`
and `apps/macos/Sources/TerminalKit/Resources/ghostty-resources` symlinked from the main
checkout. The ignore patterns are slashless because git does not treat a symlink as a
directory. `bin/build-ghosttykit` stamps the xcframework with its inputs (the ghostty pin,
the zen-server pin, the patches, `bin/lib/ghostty-patches.sh`, the script), the same inputs as CI's cache key, and `bin/run`, `bin/check`
and `bin/release` refuse one whose stamp differs, so a worktree that adds a patch rebuilds
rather than link the main checkout's older build.

**ZenTermCore is built from `core/crates/zenterm-core`** (`bin/build-zenterm-core`) into
the gitignored `Frameworks/ZenTermCoreFFI.xcframework` (static `zenterm_coreFFI.framework`,
keeping headers out of `Products/Debug/include/` so they do not collide with `GhosttyKit`'s
umbrella header) and `core/ZenTermCore/Sources/ZenTermCore/zenterm_core.swift`, using Rust
from `mise.toml`. `bin/build-stamp` stamps it with `core/` sources, `mise.toml`,
`bin/build-zenterm-core` and `bin/lib/zenterm-core.sh`, and `bin/run`, `bin/check`, and `bin/release` refuse a missing or
stale build. Both `bin/build-zenterm-core` and `bin/linux-zen` generate the bindings
unformatted through `bin/lib/zenterm-core.sh`, so either writes the same `zenterm_core.swift`.

**ZenTerm Server is built from the pinned `vendor/zen-server` submodule**
(`bin/build-zenterm-server`) into the gitignored `Server/ZenTerm Server.app`, with Rust
and Zig from `mise.toml`. The build refuses a zen-server pin whose `vendor/ghostty` differs
from the app's, and applies the same `patches/ghostty-*.patch` to the server's ghostty, and
zen-server's own build adds the `kitty-upload.patch` GhosttyKit takes from it, so the
server's libghostty-vt and the surface's libghostty are the same patched ghostty. A terminal
with no viewer runs at the server's headless size, so the server's own reflow decides what a
reattach paints. The same script builds a static musl server per Linux `uname -m` into
`Server/linux/<arch>/` (`aarch64`, `x86_64`) through zen-server's `scripts/zenterm-server --linux`,
with Zig as the C compiler and linker, and puts beside it the `xterm-ghostty` terminfo source
(`terminfo/xterm-ghostty.terminfo`, from `infocmp -x`) and ghostty's `shell-integration/`, both
taken from the GhosttyKit build of the same pin. `bin/build-stamp` stamps them with the zen-server
pin, the ghostty pin, the script, `bin/build-ghosttykit`, `mise.toml`, the patches and
`bin/lib/ghostty-patches.sh`, and `bin/run`, `bin/check` and `bin/release` refuse a
missing or stale one as they do GhosttyKit.

**A pane draws its terminal's grid, not its own, while another viewer sets the size.** Each
attach asks for `resize_notifications` and `size_owner`, so the server sends the terminal's size
and the core id of the machine whose viewer sets it, or that none does, on the stream. `ServerTerminalLink` gives that grid to
`GhosttyHostView.drawnGrid`, which sizes libghostty from it, and holds output until libghostty
takes it. libghostty draws into `GhosttyCanvasView`, a child the host view clips and routes events
through: at least the pane's size, anchored top-left, and shifted up to keep the cursor's row in
the pane. The link still reports the pane's own fitted grid, so typing into it takes the size back.
Among the viewers showing a terminal, the server gives the size to the one typed or pasted into
last, else the one that showed it last; resizing or focusing never takes it. A pane that is not
shown never sets its terminal's size: a background tab, a hidden float or drawer, a workspace not
shown, a minimized window or the hidden app. The link tells the server with `shown` on the attach
and a `SHOWN` frame after it, which `SurfaceVisibility` settles once per main-thread turn, so a
canvas rebuild that takes every pane out of its window sends nothing. Once another viewer sets
the size and the two grids differ, the pane's header names that viewer (`TerminalSizeOwner`). It
stays while a refit makes the grids match, until the owner changes, since hiding a header it
opened would refit the pane.

**ZenTerm builds ghostty with the patches in `patches/ghostty-*.patch`.** `bin/build-ghosttykit`
and `bin/build-zenterm-server` apply each to their pinned source before the build and reverse it
after (`bin/lib/ghostty-patches.sh`), so the checkout stays at its pin, and stop on a patch that
no longer applies. Every pin move re-applies them
and rebases any that fail. `ghostty-program-status.patch` makes termio answer the OSC 7501
support query and raise `GHOSTTY_ACTION_PROGRAM_STATUS` with the program's own report (state,
kind, app, decoded msg and title), dropping reports about a sub-record (`id=`). The answer
matters as much as the action: Claude Code sends 7501 only to a terminal that answers its query.
`ghostty-surface-birth-overrides.patch` keeps a new surface's command, environment, initial
input and `wait-after-command` when its config is rebuilt at birth for a color scheme that
differs from the one the app config was built with. `ghostty-surface-message-id.patch` tags
each surface message with the surface's id and drops one whose id no longer matches: a freed
surface's address is reused by the next one, so a pointer alone would hand a closed pane's queued
exit to a new pane. `ghostty-grid-access.patch` adds the calls behind `TerminalGrid`
(tracked marks, row reads, the grid's state, setting the selection), lets screen points reach past
the viewport's height, puts a mark on the selected match's start, made under the renderer lock
on the search thread, on `GHOSTTY_ACTION_SEARCH_SELECTED` for the receiver to own, and
sends `GHOSTTY_ACTION_SELECTION_CHANGED` when a screen clear or a screen switch hides the
selection. libghostty sends that action holding the terminal lock, so the surface relays it a
turn later. `ghostty-resize-scroll-report.patch` marks the first scrollbar report drawn after a
resize that changes the grid as `resized`, and sends it even when the scrollbar is unchanged.
`ghostty-external-io.patch` adds an `external` termio backend that runs no command: the host
pushes program output with `ghostty_surface_external_output`, and the surface's typed input,
its query replies, its resizes with the cell size in pixels, and its focus changes go to
separate host callbacks on the IO thread. Every write the stream handler or a report makes is
a reply, as are the surface's title report and clipboard answers. On this backend termio sends
no in-band focus report. `GhosttySurface.startExternal` starts a surface on it. A feed can
wait on libghostty's app mailbox, which only main drains, so `GhosttyExternalIO` holds no
state lock across the feed, and terminating or releasing the surface puts its free off until
a feed in flight leaves, never waiting on it. libghostty's surface userdata is a
`GhosttySurfaceHandle` that reads nil once the surface is gone.
`ghostty-reflow-prompt-start.patch` keeps a wrapped prompt's start mark on its first row
through a reflow: a wrap continuation joined onto that row leaves its mark alone, and a row
split off mid-line is a prompt continuation, never a second start.
`ghostty-zen-cursor-moved.patch` raises `GHOSTTY_ACTION_CURSOR_MOVED` with the rectangle and color
of the cursor each time it is drawn somewhere new. `CursorTrailTracker` draws the cursor trail from
it in a view over every pane, because a ghostty shader cannot draw past its own pane and redraws a
focused one on every frame.

**zen-server owns the Kitty upload patch, and both builds use its one copy.**
`crates/ghostty-vt/kitty-upload.patch` in `vendor/zen-server` drops an unfinished image or
frame upload once its data passes the terminal's image storage limit. zen-server's Cargo build applies it to
its own copy of ghostty, so `bin/build-zenterm-server` does not. `bin/build-ghosttykit` checks
out the zen-server pin and applies it after `patches/ghostty-*.patch`. The GhosttyKit stamp and
CI's cache key hold the zen-server pin, not the file's hash, because `bin/build-stamp` runs where
the submodule is not checked out. So every zen-server pin move rebuilds GhosttyKit.

**Logging.** `Log` tees to `os.Logger` and `~/Library/Logs/ZenTerm/zen-term.log`
(off-main; `debug` lines only with `debug = true` or `ZENTERM_LOG_VERBOSE=1`). Each build
flavor other than the installed app writes `zen-term-<flavor>.log`, so builds running
together never interleave. Export Diagnostics (`DiagnosticsBundleBuilder`) and the Support page
(`SettingsSupportSection`) share `SystemReport`, and never carry the environment or config. The bundle adds the app's server session's `core.log`, `holder.log` and a
`terminals.json` cut to the record fields `DiagnosticsBundleBuilder` lists, so no command
line, folder, environment or typed input leaves the machine. With the server in use it also
adds `status.txt`, `ServerEndpoint.statusReport`: the core's version, pid and executable path,
whether that is the bundled server, the live terminal count, each holder, and
`TerminalServer.directStartsReport`, the count of panes run directly because their server
terminal did not start.

## Test targets

`IntegrationTests` is the test target for live AppKit wiring, WebKit, libghostty,
ZenTerm Server, and subprocess contracts. It is the only consumer of
`ServerTestSupport`, which runs the real server. Unit targets exercise logic through injected
dependencies. Shared test fixtures live in `ZenTermTestSupport`. App-specific
fixtures live in `ZenTermAppTestSupport`.

**A module that a shared test target imports is a library, never an executable.** SwiftPM orders a
test bundle after an executable's module, but not a test target other test targets depend on.
`ZenTermAppTestSupport` would then compile before `ZenTerm`'s module exists, or against an old one.

## The backend

- **Config is app-global.** One `ghostty_app_t` per process. `applyAppearance` calls
  `GhosttyApp.shared.updateConfig`, deduped by generated text. There is no per-surface
  theming.
- **Config comes only from files.** `GhosttyConfigWriter` writes
  `$TMPDIR/zenterm-ghostty-config-<pid>` and never loads the user's
  `~/.config/ghostty`. Per-surface configs are cached by text because each push is a
  synchronous write and parse on main.
- **`updateSurfaceConfig` pushes one surface's config** (a pane whose color scheme
  changed). It must carry that surface's font size, or libghostty resets a
  stepped size to the config's.
- **A stepped font size stops following config.** `setFontSize` marks the surface
  `font_size_adjusted`, after which reloads skip its font, so the chrome re-pushes
  `SessionFontSize.points` after every `applyAppearance`.
- **The `theme` line names two settings-free files on purpose.** libghostty answers DSR 996
  from conditional theme state, which follows the pane's scheme only when `theme` is a
  light/dark pair with differing paths. The files hold only comments. On a pin bump, diff `ghostty +show-config` with and
  without the line: only `window-theme` may move.
- **A surface is born with the app's color scheme.** A program can ask before
  `ghostty_surface_set_color_scheme` lands, so `GhosttyApp` moves the app's scheme to the
  theme's before each birth, and libghostty rebuilds the new surface's config for that
  scheme, keeping its overrides through `ghostty-surface-birth-overrides.patch`.
- **Layer opacity follows `background-alpha` only.**
- **`GHOSTTY_RESOURCES_DIR` is force-overridden** against Ghostty.app's inherited one.
- **Re-entrancy:** freeing a surface from inside `ghostty_app_tick` is a use-after-free,
  so those actions defer to `DispatchQueue.main.async`.
- **Teardown sweeps process sessions, not process groups.** libghostty's `SIGHUP` misses
  background jobs, `nohup` and children in their own group. `ShellSessionLedger` records
  every session; `ShellSessionReaper` sweeps those whose leader exited (`SIGTERM`, 150ms,
  `SIGKILL`, off-main), watching each leader with a kqueue exit source. Closes in the same
  main queue turn share one process table walk. Each close also records the terminal's
  foreground session if its leader is a direct child of the app. This catches a shell
  that starts after the walk. The ledger tracks sessions across the app.
- **Quit drives teardown by hand.** `windowWillClose` does not fire on termination, so
  `applicationShouldTerminate` tears down every window and waits (capped) on
  `ShellSessionReaper.drainForQuit` and the worktree removal tracker. Shell sampling and
  the quit drain share a serial worker. Main arms the quit deadline before queuing the drain.
- **Every input event libghostty sees is an explicit `NSView` override.** Nothing
  catches the rest, so a missing override drops events silently. Modifier events carry
  which side moved (`ghosttySidedMods`, key events only; mouse callbacks take unsided
  `ghosttyMods` or every row redraws). `GhosttyHostView` forwards a release only for a
  press it reported, and that ledger is also what makes `modifiersDidChange` idempotent.
- **Key text is sent only from 0x20 up**; control keys encode from keycode and mods.

### What the backend will and won't do

- **`paste` is the real bracketed paste path** (`ghostty_surface_text`). Multi-line text
  arrives as one block and skips the unsafe-paste prompt, and control bytes become spaces.
  To submit, call `submit()`, which writes Return outside the paste: a `"\r"` paste lands
  inside the brackets, where zsh inserts it as text.
- **Links open on ⌘-click only**; ⌘-hover shows `LinkPreviewView`, with control, zero-width
  and direction-changing characters written out as `\u{XXXX}`. libghostty reports the click holding its
  renderer lock, which a focus change waits on, so `ClickedLink` opens the link a turn later.
- **⌘-click reaches a web link under a captured mouse only in a pane on another machine.** While a
  program captures the mouse, libghostty looks for links only under Shift. `CapturedLinkPointer`
  adds Shift for that look alone. It keeps a press on a web link from the program, and the release
  opens the link if ⌘ is still held and the pointer never left the cell. Every other press, drag and
  scroll reaches the program as before. libghostty ignores a position within a pixel of the one it
  holds, so each look retires the pointer first. A program on SGR pixel reports (mode 1016) sees
  each look as a Shift motion.
- **A program's link is checked before it opens.** libghostty marks an OSC 8 link `OSC8` and a
  link it found in the text `UNKNOWN`. `ClickedLink` opens a found link unchecked. A program's
  link opens on its own only for `http` and `https` with a host and `mailto` with an address.
  `ProgramLinkPolicy` judges a file after `..`, symlinks and one Finder alias resolve, off the
  main thread. Any other scheme, and a file that runs no code, waits on a confirm naming what
  opens it (`HeldLinkPrompt`). An app or other bundle, a script, a launching file such as
  `.command` or `.fileloc`, an executable file with no known type, a missing file, hidden
  characters, or a link that names nothing are refused with a toast. In a pane on another
  machine, a program's file link must name that machine, its name must not launch or script,
  and the confirm hands it to `RemoteFileOpener`.
- **A path link may end in `:line` or `:line:column`.** `LinkedFile` gives the paths it can name, the
  literal one first, and the first that exists opens. This Mac's disk is read off the main thread,
  and another machine's by `RemoteFileOpener`'s script. `ProgramLinkPolicy` judges the file that
  exists here, and every name the link can open there. A found link whose numbers were dropped asks
  before it opens a file that runs code here, since a line number asks to read it. libghostty finds a relative path only when it
  holds a slash, so a bare `main.rs:10` is no link, and joins one to the pane's folder only when the
  literal file exists, so `TerminalLinkTarget` joins the rest.
- **A right-click looks for its link the way ⌘ does.** `CapturedLinkPointer.link(at:restoring:)` reports the
  pointer under ⌘, or ⌘⇧ while the mouse is captured, reads the hover, and puts the pointer back. A hover
  carries text and no `OSC8` mark, so `TerminalLink` counts a link as found in the text only when it is a
  path the screen shows under the pointer (`ShownLink`). Every other link is judged as a program's.
- **A right-click opens a file link as a page.** The menu offers Open in ZenTerm by the path's extension
  (`PageFileKind.isShown`), so it opens without a disk read. That list holds types ZenTerm Server
  names and WebKit shows, and the code, config and log types it sends as plain text once their first bytes
  read as text. A name with no extension counts as text. A page downloads any other file. The path drops its
  line and column, and the line becomes the page address's `#L42`.
  The file is then found past its symlinks, off the main thread: `TerminalLink.fileOnThisMac()` here, and
  `RemoteFileOpener.resolve` with one `sh` script through `machine.exec` on another machine. `OpenPages`
  judges and loads the resolved file, since the server types that file and serves nothing outside its
  folder. A folder, a missing file, or a resolved type no page shows opens nothing and shows a toast. A
  program's link to an HTML or SVG file asks first, since the page runs its scripts.
- **No per-pane user variable.** `OSC 1337 SetUserVar` is unimplemented upstream. Pane
  signals ride the nav socket (`$ZEN_SOCK`, `$ZEN_PANE`).
- **The scrollback scrolls by the pixel.** libghostty's viewport moves by whole rows, so
  `ghostty-zen-scroll-shift.patch` draws the grid shifted by the fraction left over, and past either end.
  libghostty holds the position, and anything else that moves the viewport drops the fraction.
  `ScrollbackScroller` sets it from trackpad and wheel events through `ScrollPhysics`. A program that takes
  the wheel, or the alternate screen, still scrolls by whole rows. `ghostty-scroll-remainder.patch` keeps
  the part of a row each of those steps leaves over.
- **A program can recolor its own pane only.** OSC 11 is applied below the seam;
  `surface(_:backgroundDidChange:)` repaints that pane's fill, reset included, and every
  `ChromeTheme` role stays `Theme.current`. Two gaps are upstream: a theme change after
  OSC 11 leaves that surface's background behind, and OSC 21 emits no change at all.

## The pane tree

`PaneKit`: no AppKit import, no global state, ids supplied by callers.

```swift
public indirect enum PaneNode {
    case leaf(PaneID)
    case split(id: SplitID, axis: SplitAxis, ratio: Double, a: PaneNode, b: PaneNode)
}
```

`PaneTree` is a value type. `.vertical` is side by side, `.horizontal` is stacked.
`closing(_:)` returns nil for "closed the only leaf".

**A running shell survives a restructure** in two halves:
`PaneSurfaceRegistry.apply(diff)` creates and terminates leaves and touches nothing
retained, and `PaneCanvasController.rebuildViews()` keeps `hostByLeaf` so hosts are
reparented rather than rebuilt.

`PaneCanvasController` owns the tree, the registry and per-leaf state, and is every
pane's `TerminalSurfaceDelegate`. Zoom changes only what `rebuildViews()` mounts at the
root. Keyboard resize, a tiled divider drag and `pane.resize` share one apply, `PaneTree.movingDivider`: every pane
keeps its floor (`PaneFloor`: 240pt wide, 160pt tall), and a pane at its floor is pushed along, taking room
from the panes past it, so a divider stops only when every pane on that side is at its floor. It changes
ratios and swaps their constraints in place. The Move Pane, Flip and Equalize commands, `pane.move` and
`pane.arrange` share another, `PaneCanvasController.rearrange`: a `PaneRearrangement` runs one `PaneTree` operation and
the new tree renders as a split's does, unless a pane would go under its floor. A pane moves to another tab
alive: `PaneCanvasController.release` and `PaneFloats.release` give up a `PaneInTransit`, which carries the live
`PaneContent`, the token, the `SurfaceID` and the record, and `receive` on either files it in the other tab, so
nothing detaches or restarts. `TabController` releases and receives a drawer's pane the same way. A move onto an occupied
drawer swaps: `PaneCanvasController.exchange` puts the drawer's pane in the leaf the moved pane held, so every split
and ratio stays. Scratch gives up and takes a pane by `ToolFloatController.releaseScratch` and `receiveScratch`, and swaps
as a drawer does. `WindowWorkspacesCoordinator.movePane` moves the pane's attention entry, relabels
its terminal for the new tab and workspace, sets or clears `zen.tool` when Scratch is involved, and closes a tab left with no tiled pane. When that close would stop a
program, `PaneCanvasController.release(token:startingShellIn:)` keeps the leaf and starts a shell there. An incoming
layout uses the same release. A pane also moves by a drag of its `PaneHeader`, in a tiled pane or a drawer. `TabController` runs one
`PaneDrag` per drag: it mounts a `PaneDropOverlay` over the canvas and drawers, and asks what lies under the pointer.
`PaneDropAreas`, a pure type, turns the slot and its `PaneDrop` into the `PaneDropMark` the overlay draws: an area inside
the target pane, an insertion line, or a drawer's bar.
`DragHandle` turns the press into the drag, for a header, a tab chip and a nav row alike. It follows the pointer with a
local event monitor, so a drag goes on when the pressed view leaves the window, as a header does when its drag shows
another tab. It takes Escape first in `KeyInterceptor.route`, before a capture, a chord or a mode. `PaneTree.slot(at:)` turns the drawn frames
and a point into a `PaneSlot`, and `PaneTree.drop` gives the frame the pane takes there from `placing` and
`PaneNode.frames(in:gap:)`, or refuses under `PaneFloor`. The middle third of a pane is `PaneSlot.swap`, which `placing`
answers with `PaneTree.swapping`: the two leaves trade places and no split changes. A pane's card never moves the
window: a terminal, a `PaneHeader` and a `PanelHostView` answer false to `mouseDownCanMoveWindow`, and
`PanelHostView.hitTest` takes a press on its padding itself. Inside the titlebar AppKit moves the window whatever the
content view under the press answers, and `HostWindow` stretches the titlebar over the top of the canvas to place the
window buttons. So `HostWindow.update` keeps a `TitlebarStillView` in the titlebar over each pane card that reaches
into it. The gutter around the cards stays uncovered and moves the window. The overlay marks the drop and no pane moves until the
release. The window performs the drop (`WindowWorkspacesCoordinator.connectHeaders`), behind the offline gate the
keyboard move has: a slot takes the tab's own tiled pane through `PaneCanvasController.place`, and a drawer's or another
tab's pane through `movePane`, as a drawer takes any pane, so the refusals are the keyboard move's. `PaneDropRoute` picks
the path. A drawer's pane on a swap slot is the tiled pane's `movePane` to that drawer, so the drawer swap does the trade. `TabPanelFrames` gives the frame a drawer takes once it opens.
`pane.move` with `beside`, `between`, `swap` or `layout_edge` reaches the same slots (`ControlResponder+PaneSlot`).

`NavDrags` runs a window's drags over the tab bar and the nav, of a pane, a tab or a workspace. At each move it hands
the chip and row frames to `NavDropPlan`, a pure type that answers what shows, what a release does, and what holding
a pane or a tab there shows. `NavDrag` draws that answer in a `NavDropOverlay` over the window and waits out the hold. The overlay also
holds the tooltip that follows the pointer through every drag. A dragged pane
also has its tab's `PaneDrag`, which starts again in the tab a hold shows. A target in the bar or the nav wins over a
slot. A drop runs `movePane`, `moveTab`, `stepTab` or `moveWorkspace`, so its refusals are the commands'. A pane that
closes ends its drag through `onPaneTokensReleased`.

Move Pane To and Move Tab To open `MovePickerOverlay`. `MoveDestinations` builds its rows and leaves out every
place the move would refuse, since a palette row has no disabled state. `MovePickers` gathers the window's
workspaces for it, performs a pick through `movePaneByHand` or `moveTab`, and keeps the order tabs were last shown
in, which is not saved. The command moves the active tab, and a tab's menu moves the tab it opened on. A split refuses
unless the pane holds two panes at the floor, and its other side meets its floor too. A window
resize drag stops where a pane of the active tab meets its floor (`HostWindow.sizeKeepingPaneFloors`), and
`setFrameWithinLimits` grows a restored or pre-fill frame to hold the floors, as far as the screen allows.
Each leaf container holds its floor just below `windowSizeStayPut`, and each ratio below that, a nested
ratio below every ratio above it. So a ratio that breaks a floor, restored or left by a squeeze, renders
fitted and comes back when there is room, a moved divider lands where it was put, and no floor ever
grows the window: a drawer or a docked sidebar that squeezes the canvas squeezes its panes.
Each split container owns the `SplitDivider` over its own gutter, stacked above both
children, so a nested split needs nothing extra. `launchByLeaf` keeps the spawn config
for `retryStart`.

**A leaf can be a page.** `PageKit` holds `PageSurface`, a `WKWebView` with its history, and
`TypedAddress`, which reads typed text as a URL, an existing file, a host (loopback over http) or a
search. The rules are in `zenterm-core`'s `pages`, with how an address reads in a header, which pages are kept, and
`is_loopback_page`, which decides what rides a forward and, besides a served folder, what may use `window.zen.send`. The core parses no URL and
looks for no file: each app passes the scheme and host its own parser reads, and checks the file and the address the core
hands back.
`PaneSurfaceRegistry` holds each leaf's `PaneContent`, a terminal surface or a page, made
from what the leaf opens as (`PaneContent.Opening`), so each call site that reads a leaf says what a
page means there. `PaneHandle` carries the same content to the control socket. A page has a nav token and a
`PaneRecord`, closes when its parent's terminal ends, and lists as `kind: page`. Its header holds back and
reload, and clicking its read-only address pill opens the pane-width address picker. The control socket reaches it through
`page.open`, `page.navigate`, `page.read`, `page.eval`, `page.console` and `page.wait`, which
`PageResponder` answers, as it answers `pane.focus` and `pane.close` addressed to a page.
`PageBridgeRelay` injects `window.zen.send(value)` on main frames under served folders or loopback
hosts. The checks on a message, JSON, a 16 KiB UTF-8 cap and no `<zen` or `</zen` tag, are `zenterm-core`'s
`page_message_refusal` and the shared `bridge.js`. A message resolves a held `PageMessages` wait for `page.wait`
(`reason: "message"`), or else `PageMessageDelivery` wraps the JSON without a `reply` attribute and sends it through
`TerminalServer.send` to the page's running, unblocked `PaneRecord.parent` agent, refused in the order
`page_delivery_refusal` gives.

**A drawer can hold a page.** `TabController` keeps one `Drawer` per edge: its `PaneContent`, panel and
token, and the record a pane brings when it moves in. `PagePanel` builds the header and host for a page in a pane or a drawer. A drawer's page runs no
program, so it counts as no busy or hidden running drawer, and closing it frees the edge for a shell.

**A page can keep a size of its own.** `PageSurface.viewport` fixes the frame of the web view inside `PageFrameView`,
from the top left, so no layout code reads it. A page larger than its pane shrinks to fit: the web view's parent keeps
bounds of the viewport's size in a smaller frame, which `PageFrameView` sets again each time the pane resizes. AppKit
converts pointer events and menu positions through those bounds, and the page's own size and `devicePixelRatio` stay
the same. The cover and a failed load's card sit beside that parent, so they never shrink. The viewport goes with the
`PageSurface` when the page moves, and the layout does not store it. `page.resize` waits until the page reports the
size, since WebKit applies a new size in steps and a script run between them reads the old one.

**A hidden page can animate for one `page.eval`.** WebKit gives a page animation frames only in a window macOS draws.
`PageSurface.animating(in:_:)` puts the web view's parent in `PageAnimationHost`, at the bottom of the window's content
view. The host is empty, clips and is clear, so the page draws nothing.
`PageFrameView` takes the page back whenever it enters a window, and when the last call ends. The script starts after an
animation frame, and `PageAnimationWatch` notes a window that macOS stops drawing during it.

**Scratch can hold a page.** `LiveFloat` holds its `PaneContent`, and the page's delegate stays the tab. `page.open` puts one
there or in a drawer by one set of rules, `PageReplacement`, for what it may replace. Its
`PaneHandle.location` is `.scratch`, which `zen` reads as it reads a split. An agent's page float is `.float`, which
`PageResponder.floatRefusal` keeps unread.

**Scratch's header moves its pane back.** The palette closes a float to open, so the header has a button
(`PaneHeader.Control.moveToLayout`) that runs Move Pane to Tab Layout. That command, the picker's
Tab Layout row and `pane.move` with the pane's own tab all reach `movePane(_:to: .tab)`. A tab's only tiled pane sent
to its own empty drawer or Scratch starts that place's shell first, then swaps with it.

**A page loads any http address.** The bundle's Info.plist, which `bin/package-app` writes, sets
`NSAllowsArbitraryLoadsInWebContent`: App Transport Security stops applying to WebKit, and the app's
own connections, Sparkle's among them, keep it. `PageFavicons` fetches through its own session, so a
plain-http site other than bare `localhost` shows the Web chip. A `swift run` build has no bundle, so ATS never
applies to it, and only a packaged app shows the policy. A load that fails records a `PageFailure`,
and `PageFailureView` covers the page with the words `zenterm-core`'s `page_failure_copy` gives it, while `page.open`
and `page.navigate` answer with WebKit's message. While it covers the page, `PageSurface` reports the
failed address and none of the page's title, status or favicon (`PageShown`), and Back from a load
that failed before it committed uncovers the page beneath. A page opened from a file also fails when
its folder answers 404 for the file, or when its folder is missing or its machine out of reach
(`PageFailure.missing`). `PageFolders` asks for a refused folder again while a page holds it, and the
page loads once it is served, as the folder's watch reloads a 404 once the file appears.

**A page's right-click menu is WebKit's, edited.** AppKit calls `PageWebView.willOpenMenu` for it, and never for
a page that cancels `contextmenu`. `PageContextMenu` rebuilds the menu from `PageMenuLayout`, a pure function of WebKit's
item identifiers and the page's `PageMenuState`. Look Up, Translate, Share, spelling and media controls stay. A menu with
no identifier it knows is left alone, as while a page with no history loads, since WebKit's Stop item has none.
WebKit gives no public URL for the link under the pointer, so each link, image, media or frame item runs WebKit's own
new-window item and takes the request that `createWebViewWith` then receives. A `target=_blank` link or a script's window
has no choice waiting and loads in place. The URL is mapped back from its forward or its served folder first. The
chrome opens a new tab or a pane to the right through `PageSurfaceDelegate`, and only a pane in the split tree with room
beside it offers the pane. WebKit's own download items reach no public delegate, so `PageDownloadSaver` starts the
download, without asking first. `PageSurface.actions` and `perform(_:)` hold the page's items: Back, Forward, Reload, Copy
Page Address, and Open in Browser, or for a file Show in Finder, Open in Default App and Copy Path. Another
machine's files and loopback pages open in no app on this Mac.

**The address field lists the pages shown in any pane.** `PageHistory.shared` holds the newest 200
pages as `RecentPage`s: the file or URL a page loads from again, never a served URL or a temporary file, and the id of its
machine. A pane records the page it shows once the load ends. A reload leaves its place, and so does a new title,
which is kept once it has stood for a second. The history reads and writes `page-history.<flavor>.json` beside the control socket, off the main
thread, only in the app that holds its flavor's socket. It checks this Mac's files off the main thread when it loads and each time an
address list opens. `listed` leaves out the missing ones, and `pages` keeps them, so a file that comes back lists again. An open
picker reads the list again when a check changes it, or when typing resumes if a row is highlighted. `PageAddressList` shows the top 20 that match what is typed, and leaves out a page the pane's
own history or an open pane already lists. Picking one loads it in the pane, or in a new tab of a
workspace on its machine when the pane's machine is another, since a pane's sign-ins and forwards belong to one.

**A site's chip is its favicon.** When a load finishes, `PageSurface` asks `PageFavicons` for its
site's icon: the best `<link rel="icon">` or `apple-touch-icon` for the chip (`PageIconLink`), else
`/favicon.ico`. `PageFavicons` fetches and decodes off the main thread and keeps one answer per
site for the app's run. A site with no usable icon is asked again when its page reloads. A site is the page's origin, with its
machine for a loopback page on another machine, whose fetch goes to this Mac's end of the page's
forward. A page showing a file has no site, so it fetches nothing.

**A page float holds a page a person acts on.** `PageFloats`, which each `TabController` owns, shows
one in a `SurfaceFloatOverlay` inside the tab's own view, so a tab switch hides it with its tab
and it never passes through `ToolFloatController`. Its `PaneHandle` is
a float, so `PageResponder` refuses to read it, run script in it or capture it, a snapshot of
any pane of its tab is refused since the capture would show the float, and the layout keeps none. `PageSurface.visits` keeps the main-frame URLs a page goes to, from its `url`, so
`page.wait` answers a callback the person reached before the agent asked.

**A file loads over http from ZenTerm Server.** WebKit's `loadFileURL` gives a page no origin, so
its `fetch` of a file beside it fails and its module scripts never run. `PageSurface` asks its
`PageFolderServer` for the folder's URL, which `folder.serve` answers from a listener on
`127.0.0.1` with a random token as its first path segment, and loads the file under it. The page
keeps a folder while its current page or its back and forward lists hold one of the folder's
URLs, and `source` maps a served URL back to the file, so the header and the layout keep the
path. A page that goes to a served URL of a folder this Mac serves for another page, as when an agent opens the
address `zen pane open` printed, holds that folder too, so it records the file and not an address a later server
run no longer serves. The layout records the folders that served the page and its history entries. A restore
serves those folders before applying WebKit's saved history. If a folder returns a different
origin, restore loads the saved page at its new address. `PageFolders` is the app's one holder: it counts
holds per page across every window and sends `folder.stop` when none is left, and a quit, which
ends every page, waits for those stops. The server serves a folder stopped earlier in its run at the
port and token it had while that port is free, so a relaunch keeps the page's origin and history. While it serves a
folder it holds one `folder.watch` call to the server, a long poll that answers once the folder's
files change and a burst of writes has settled, and tells each page holding the folder, which
reloads when it shows one of its files. The watch reads only the files pages have requested from the
folder, so its cost follows what the pages load, not the folder's size.
A watch that fails while a page holds its folder, as when
the server restarted, serves the folder again, since a new server run serves it at another port and
token. `PageServedHistory` then puts the new address in WebKit's saved history and restores that, so
each page showing one of the folder's files loads it there and Back and Forward reach the rest. The
file shown loads at its new address before the restore, because WebKit ends the web process when a
restored state gives the document shown another origin. A page showing something else stays as it is until Back or
Forward reaches one of the old addresses. The server polls rather than watching through each
platform's own file events, so it needs no dependency and works the same on every machine.

**A Markdown file renders in place.** ZenTerm Server sends a `.md` or `.markdown` file as plain text, and the
page loads it at its own URL like any served file, so history, reload on change and restore and a
forward need nothing of their own. A user script in the `markdown` content world, which the page's
scripts cannot reach, runs markdown-it over the text at `DOMContentLoaded` and replaces the body
with the rendering. `PageSurface` adds that script only when a main-frame load's URL, or its
response's, names a `.md` or `.markdown` file, so no other page carries it. The parser, the Prism code highlighter, the renderer and its stylesheet ship in
`Pages/markdown` of the AgentSetup bundle, the one copy that `zen page new` also reads, and reach `PageSurface` as a `PageMarkdown`. `zenterm-core`'s `page_renderer_script` builds the Markdown, text and table renderers' scripts from those files, with the document check and limits each runs under. Fenced code with a language Prism
knows takes the terminal's ANSI palette. Its stylesheet is the page base stylesheet plus the
Markdown-only rules, which set a centered reading column. A quote whose first line is only `[!NOTE]`, `[!TIP]`,
`[!IMPORTANT]`, `[!WARNING]` or `[!CAUTION]` renders as a callout. HTML in the file shows as text.

**A `mermaid` block draws as a diagram.** Mermaid is over 5 MB, so the renderer asks for it only when
the text holds such a block. It posts to `PageMarkdownRelay`, a handler in the `markdown` content
world, and the app evaluates Mermaid in that world. The renderer builds Mermaid's colors and its
extra CSS from the page's `--zen-*` variables. That CSS has no `!important`, so a color the diagram's
source sets wins. A page with no theme takes Mermaid's own colors, its dark ones when the page's text is
light. A top-level diagram may run wider than the column. Each keeps a minimum width from its
`viewBox`, so a narrow pane scrolls it instead of shrinking its labels. After `PageUserScripts` applies a theme it calls `zenMarkdown.redraw()`,
which draws again when those values changed. A block Mermaid cannot draw keeps its source, shows the
error, and reaches `PageConsole` through the same handler. `PageSurface.settled` waits for
`zenMarkdown.drawn()`, so a read after a load sees the diagrams, and `PageReloadScroll` places the
page again after it, since drawing changes the page's height.

**A reload keeps the page and its panels where they are scrolled.** `PageSurface.reload` and a change in a served
folder share `PageReloadScroll`. It reads the offsets when the reload's response arrives, and holds the response for
the answer, at most 2 seconds, so WebKit still shows the old document. It places each area again as the new one grows,
until 5 seconds after the load. A click, touch, wheel or key ends it, and an area something else moved is left there.
A panel is matched by an id only it has, or by the tag and class of each element down to it, with like siblings told
apart by how their text starts. A panel with no certain match is skipped. Panels in shadow roots and frames are not
kept.

**A served page takes the theme.** `PageTheme.variables` builds `--zen-*` CSS variables from
`Theme.current` and the chrome's tokens, and `PageSurface.theme` holds them. A user script in the
`theme` content world adopts them as a stylesheet on the root of a main-frame page whose URL maps
to a file under a served folder, or that renders Markdown, so a dev server's or a site's page gets
none. A page that declares `<meta name="zen-theme" content="base">` also adopts
`Resources/page/base.css`, which reads only `--zen-*` variables and sits in a cascade layer so the
page's own rules win. An image, video, sound or text file served on its own adopts
`Resources/page/file.css` instead, by the type the server sent (`PageThemeScript.showsFile`): the theme's
background, centered. WebKit draws a PDF itself, so its page takes none. A served text file also takes `PageCode`, a
user script in the `code` content world. It numbers the lines, colors them with the Markdown renderer's Prism
when the extension names a bundled language, and marks and scrolls to the line in the address's `#L42`. Past
500,000 characters it adds no colors, and past 2,000,000 no numbers. A served `.csv` or `.tsv` file takes `PageTable`
instead, in the `table` content world: a table whose first row is the header, cut at the row that reaches 100,000
cells. A page host's `reapplyTheme`, a pane's `PanelHostView` or a float's overlay,
sets `theme`, which restyles the shown page in place and replaces the user script for later loads.
Each commit applies `theme` again, since a page Back restores from WebKit's page cache runs no user script.

**A page on another machine reaches its loopback through a forward.** A page in a tab whose
machine is another one gets a `MachinePageTunnel`, and `PageSurface` sends each http load to a
loopback host, a followed main-frame link to one, and a reload, through it. The tunnel asks
`PageForwards.shared`, which calls ZenTerm Server's `machine.forward`: the server adds `ssh -O
forward` to the machine's ControlMaster login, or opens a batch-mode one, and answers with this
Mac's port. A `*.localhost` page keeps its host name in the forwarded URL, so a
multi-tenant dev server reads it in the Host header, with this Mac's port. `PageSurface.url` maps the local port back, so the layout and the control socket hold
the machine's address. Remote panes restore that address through a new forward. WebKit history
is saved for this Mac's panes only because it can contain ports assigned to forwards.
`PageForwards` counts the panes riding each forward and calls
`machine.unforward` when the last one ends. A subresource on another loopback port loads on this
Mac. A file path in such a page is the machine's: `TypedAddress` reads text shaped like a path
without looking at this Mac's disk, `PageFolders` keys each folder by its machine and sends
`folder.serve`, `folder.watch` and `folder.stop` with `on` naming it, and the page loads the
served URL through its tunnel.

**Pages have separate website stores by machine and agent.** `PageSurface` uses WebKit's
default store for the person's pages on this Mac. The person's remote pages use a persistent
`WKWebsiteDataStore` identified by their machine's stable ID. An agent's pages use a persistent
store identified by the page's machine and the nearest live agent's terminal identity at open.
This lets a sign-in in the agent's float carry to its split, tab and drawer pages. The layout
keeps that identity, so a restored page reopens its store. A terminal run without ZenTerm Server
uses its pane token with an app instance ID. `zenterm-core`'s `page_store_key` names each store. The Mac hashes
the key into the store's identifier, and the Linux app keeps it in a folder named for the key's
bytes under its data folder's `zen-term/pages`.

`PageCallerScope` limits page commands and page snapshots and closes made by local
agent callers. It checks that a page belongs to the caller's agent and that its recorded
opener is the caller or a descendant. Local callers without a live agent in their pane or
an ancestor retain access to all pages.

**zen on another machine reaches this Mac's app through both servers.** The app registers its
control socket with its own server (`app.register`) at launch. A pane this app started on another
machine carries `zen.started-by`, this Mac's server id. `zen` sends the request as `app.call` to
that id when it needs the starter app. The pane's server routes the call over the connection
this Mac's server dialed. This Mac's server writes it to the registered socket with the calling
terminal as `caller.terminal`. `ControlResponder.admitted` turns that into the pane showing the
terminal and keeps it to `RelayedCallerScope`: a page it opens, and the pages it opened. The reply
line travels back unparsed, so neither server reads the app's protocol.

**`pane.snapshot` captures the app's own window with ScreenCaptureKit.** `PaneSnapshot` asks
`SCShareableContent.currentProcess` for the window, which lists only this process's windows and
needs no Screen Recording permission, captures the whole frame, and crops it to the pane's chrome:
its `PanelHostView`, or a float's card. The other paths fail: `cacheDisplay` draws the terminal's
Metal layer black, `WKWebView.takeSnapshot` has no header or clip, and `CGWindowListCreateImage` is
unavailable to Swift. A pane must be in the listing's active tab and drawn in the window, because a
tab that slid out of an occluded window stays in it until the slide's completion runs. A hidden tab
draws nothing into the window, so a page there is drawn by `WKWebView.takeSnapshot`, which
draws a page with no window, through `PageSurface.drawnImage`. A page with a
`viewport` is always drawn that way, since its pane can shrink it, and so is one element of a page, which
`PageElementCapture` scrolls into view, draws and scrolls back. While the screen is locked and its display sleeps, macOS
reports every window at 90% of its size and captures none, so a page is drawn the same way and a
terminal is refused.

**A page survives a relaunch.** Its layout leaf stores `page`, its last URL and its token,
beside its record, since a page has no terminal to label. Restore loads the URL in the same slot
and mints the stored token when it is free. Another writer's tree matches a page leaf by
its token, so the page keeps its history and the URL shown here until an agent navigates it. A drawer's page is stored in its
edge and restores there, open or closed as it was. A page in another machine's
workspace loads its URL on the Mac that shows it. A document with a page in Scratch uses schema 5,
since an older app would drop the page on its next write. One with an agent-owned page elsewhere uses schema
4 so older clients cannot reopen the page in the person's website store or remove its ownership.
A document with other pages uses schema 3. A document without pages uses schema 2.

**A page closes only once its parent's terminal is known to have ended.** The leaf's `page.parent`
stores the parent as `<server id>/<terminal>`, since a relaunch can give the parent's pane a new
token and a machine can be renamed. The terminal ended when its own server reports it `finished` for
any reason or answers `not_found` with `removed`, or when this app ended it with its surface, which a
person can do while its machine is out of reach. A terminal missing from a listing, a machine that
does not answer and a `removed` event are not endings: the server's snapshot holds nothing for a
machine it has not reached since it started, and closing a page there would write it out of that
machine's document. `TerminalServer.onTerminalEnded` closes the pages in every window as an ending
arrives. `PageParentCheck` asks `endedTerminals` about the open pages' parents after a launch, a
machine change, missed events and another writer's layout, and skips a machine that is not connected.
A restore first asks this Mac's server about the parents its listing does not show running. An
incoming layout closes no page by itself. A fresh terminal in the parent's own pane closes the page and
leaves the pane.

The parent token that listings and page access use is read from the pane showing that terminal, so a
restored page has none until that pane reattaches. A parent with no server terminal is stored by token
in the leaf's record. Its page closes on that token only in the app that opened it, and stays open
after a relaunch. An app that does not know `page.parent` drops it on its next write. An app showing
the page keeps the address and writes it back.

**A page follows an agent's navigation on every Mac, and a person's on none.** Both change the leaf's
`url`, so `url` moves no other Mac's page. `page.navigate` with an address, back or forward, and `page.open` over a
drawer's page, also set `agentNavigation`: the address with a new id. A Mac applying the document loads that address
when its page holds another id, then holds that id, so it never answers with a navigation of its own.
A follow asks before it saves a download. `LayoutMerge` takes the other writer's page
when only that writer's `agentNavigation` changed, so browsing not yet written here never undoes it. A
document without the field moves no page, and the field leaves the schema as it is, so an older app
reads the document and drops the field when it writes.

**A restored page keeps its history and scroll.** The page leaf also stores `sessionState`,
`WKWebView.interactionState`, read whenever the layout is captured. It is opaque and tied to
WebKit's version, so restore loads the URL instead when WebKit keeps no current item from it, and
logs that. A scroll never writes the layout: nothing records on a scroll, and `LayoutRecorder`
compares documents without session states when it decides whether the layout is settled or may
take another writer's change. A merge keeps a local scroll change on the matching page when it
takes another writer's tab. The recorder keeps the stored session state as its baseline, so the
next write includes the scroll shown here. A page with no web view yet keeps the state it was
given, and applies it when it makes one.

**A restored page shows its last image until it paints.** `PageSurface` makes its `WKWebView` the
first time its view enters a window or a call reads the page, so a page in a tab that is not
showing costs no web view, and a load asked for before then waits for it. `PageImageStore` keeps
each page's last image by token in the caches folder. Only the instance holding its build
flavor's control socket uses the cache. A page saves one after each finished load, and quit saves
each showing page's before it tears the panes down. Restore reads the image before starting
navigation and draws it top left at its own size. A client-world script removes the image two
animation frames after the document is parsed. A failed load clears the image, and a finished
load with no paint report clears it after a second. The image never goes in a server document, which each write rewrites whole.
Closing a page deletes its image. The images stay when the app keeps the layout for reopening.

## Windows, workspaces and tabs

`TabList` (TabKit) holds `order` and `activeIndex` for one workspace and always holds at
least one tab: `close` returns false when it removes the last tab. Tab shortcuts, tooltips
and keycaps derive from `order` at render time. A label is `pinnedTitle ?? liveTitle`.

`WindowController` owns one window: its workspaces, the toast presenter, tool floats, the
modal slot, tab bar and dock. Its `WindowFormsCoordinator` presents forms, pickers,
Settings and confirms, and tracks config notice cards. Its `WindowAttentionCoordinator`
derives agent state from terminal events, tracks which panes and notices the user has seen,
and renders agent rows, attention cards, tab indicators and dock badges.
Its `WindowControlCoordinator` builds control socket listings, finds panes and pages,
tracks which child panes close with their parents, and snapshots and restores window
layouts. It also adopts running terminals that have no open pane.
`WorkspaceController` owns one workspace: a `TabList`, its `TabController`s and their titles. `TabController` owns one tab: a
`PaneCanvasController`, two drawers, its float panes (`PaneFloats`) and its page floats
(`PageFloats`).

The launch window opens at the frame `WindowFrameMemory` holds, clamped into the display it
overlaps most, or centered when it holds none. Every window records its frame there when it moves,
resizes or becomes key, skipping full screen and minimized frames, so the record is the last window
the user touched and survives a crash. A filled window records the frame Fill Screen would restore.
A window with no restored sidebar state docks or collapses its sidebar as `SidebarDockMemory` holds:
the last toggle on this Mac, kept in its defaults, so it lasts across launches.
Each window's picked machine tile is in `LayoutViewMemory`. While that machine is offline or not listed
yet the sidebar shows All Machines. It returns to the picked machine at the first render with that machine
connected and no keyboard focus or open row menu in the sidebar.

- **A window starts with one workspace, with no config entry**, and always has an
  `activeWorkspace`. On a machine with nothing open that is `MachineSwitcher`'s stand-in: it holds no
  tabs, is never in `workspaces`, and is never saved, so a relaunch opens on All with the workspace
  shown before it. `KeyAction.worksOnEmptyMachine` lists the commands that run there. Closing a
  machine's last workspace stays on that machine. A workspace without a
  config entry is named for its active tab's focused terminal's folder, live, by
  zenterm-core's `workspace_name` (so at home it reads as the home folder's name). It uses the
  workspace's own folder if the focused pane is a page or has no folder.
  New Workspace uses the ⌘P query when chosen with one (its row reads `New Workspace “<query>”`).
  Two can share a name. A name change re-reads every picker (`refreshWorkspaceNames`).
  Rename Workspace pins a session name over that given name (`pinnedName ?? givenName`), the
  way Rename Tab pins a tab's. It is never written to the workspaces file, so a configured
  workspace keeps its config title as its identity, and empty clears it. A renamed worktree
  shows its name where it would show its branch: its sidebar row, the collapsed lead and
  ⌘P's row, which keeps the branch at the right.
  ⌘N opens one on the focused workspace's machine, at the end of its section, in that machine's home folder: a workspace
  is a place, and one opened on the focused pane's folder would collide with the open workspace already identified by it.
  A section's add button opens one on its own machine. A workspace is open when
  one with a config entry is open at its folder, so renaming it in Settings does not open a
  second copy.
- **Folder identity spans windows, so ⌘P never opens a second copy of a running
  workspace.** ⌘P opens a configured workspace, switches to it when this window holds it,
  and brings the window that holds it forward when another one does. A window cannot reach
  another, so it asks through
  `isWorkspaceOpenInAnotherWindow` and `revealWorkspaceInAnotherWindow`, which `AppDelegate`
  folds over its windows, skipping the asking one. A `WindowController` never raises its own
  window, so the ordering stays in `AppDelegate`.
- **The ⌘P picker is grouped by machine, under `PaletteSectionHeader`s.** New comes first: a New Workspace
  row for This Mac and for each connected machine whose layout this app can write, then Add Workspace….
  A section per machine follows, This Mac first, and a machine with nothing to list has none. With no
  other machine the row is New Workspace and the section is Workspaces, as in the sidebar. Inside one, this
  window's `WorkspaceOrder` groups come first, then the groups the other windows report through
  `openWorkspacesElsewhere` (so an unconfigured workspace running elsewhere is listed too), then
  the configured workspaces no window has open, in config order. Another machine's configured workspaces are the ones its own
  `~/.config/zen-term/workspaces` lists, read with `file.read {on}` and `~` taken as that machine's home. An
  offline machine lists only its open workspaces. A folder names a workspace on one machine, so a row of another
  machine never resolves to this Mac's entries, worktrees or git status.
  The picker opens on its first row, New Workspace (on This Mac with a second machine). With no query a refresh
  keeps the selected row, and leaves the list where it is scrolled until the user moves the selection.
  A query leaves one New Workspace row, for the machine in focus, and shows Add Workspace… only when it matches. It ranks
  within each of a machine's three blocks, never across machines, and selects the row it names in full, else its best match. A query matches a
  row's names: its title, and a worktree's folder and branch or short head. A query that matches another machine's name
  keeps everything on it, and selects its first workspace when no name matches. Add Workspace… takes the selection only
  when no workspace is listed and the query starts its name. `WorkspacePickerList`
  builds, ranks and names the rows with no view; `RepoPickerOverlay` only renders and acts on them.
  A group is its lead, its open worktrees, and the lead's unopened worktrees, so a workspace
  is listed once. Its unopened worktrees sit in a fold (`WorkspacePickerList.Fold`): the lead has a chevron after its name and state word, and every
  open of the picker starts folded. `toggleFold(at:)` is Tab and a click on the chevron. `WorkspacePickerFolds` holds what is
  unfolded, and apart from that what Tab did during the current query, which a new query drops. A query unfolds a group to
  the unopened worktrees it matches. One that matches only the workspace's name leaves it folded, and Tab shows them all.
  Open worktrees stay outside the fold. Fold and read state are not in `rowIdentity`, so a listing that lands under a
  fold replaces no row. `WorkspacePickerWorktrees` holds each configured workspace's last listing and the state of its read.
  The lead shows a spinner where the chevron goes until its first listing lands, unless git has said the folder is no repository, and a warning chip
  after a failed read. A failed read can be unfolded with no worktrees known: its row (`Row.unreadWorktrees`) stands over
  the worktrees of the last good read, and Return on it reads that workspace and its git status again. Only This Mac's
  configured workspaces have a read state. The actions menu (`menuGroups`) lists what the selected row can do. Edit Workspace… is there for a workspace configured on this Mac, never a worktree, and its form returns to the picker. Rename Workspace and Close Workspace
  act only in this window, so a workspace open in another one leaves them out. An open worktree whose folder is gone lists
  Close Workspace alone, and one open in another window gets a toast that says to close it there. A ghost lead is a selectable row that opens its configured entry, unless that
  entry is already listed or sits on another machine, when it stays a label and takes no unopened worktrees. A row's
  state (Current, Open, Other window) reads this window's active workspace, which
  `WindowController` passes in. Placement reads those lists, never `openState`, so nothing
  falls out of the list. `revealWorkspaceElsewhere` takes `(window, WorkspaceID)` because ids are minted
  per window and two windows can hold a workspace at one folder. That is a second pair of
  closures beside the folder-identity two above, not a replacement: folder identity
  deliberately ignores unconfigured workspaces and the enumeration does not.
- **`WorkspaceOrder` is the sidebar's order, derived from the window's workspace list at every read.** It is one
  section per machine: this Mac's first, then each machine the server lists in `MachineOrder`, which Settings
  changes, this Mac keeps by machine id, and a machine added later joins at the end of, then any machine only a restored workspace names. A listed machine with no workspace
  still has its section, and so does one whose document has a newer schema, though none of its workspaces restore.
  Inside a section, a
  worktree workspace keeps the `WorktreeOrigin` it opened from and nests under the open
  workspace at its parent's folder, or under a ghost row built from that origin when the
  parent is closed. A group is a folder on one machine. A new member joins the list after the group's last one
  (`WorkspaceOrder.adding`), so the group holds its place as members close and reopen. A workspace with no config
  entry is never in a group. Move Workspace Up and Down and `workspace.move` reorder the list by whole groups, inside
  one machine's section, and a worktree among its group's worktrees (`WorkspaceOrder.moving`).
  A drag of a ghost row moves its group. No command or verb does. The list's order is the layout document's, so it reaches a restart
  and every other Mac. `navigableWorkspaces` skips ghosts, and with folded machines skipped
  drives the sidebar's numbers, ⌘⌃1…9, ⌘⌃[ ], the Command Palette's Select Workspace entries,
  attention card shortcuts and a close's landing (falling back to full order only when no unfolded
  workspace remains). `slide(to:)`, `CollapsedSidebarLead`, `RunningWorkspace.listed` and `zen list`
  read the full list regardless of fold state.
- **`activate(_:)` is the single path a switch goes through**: a row click, the workspace
  chords, ⌘P, ⌘N, and revealing a background tab. An open workspace slides in on the y axis,
  from below when it sits lower in the sidebar; a new
  workspace mounts without motion, its tabs already
  started with their recipes, on the tab its launch focus names. A close's landing slides the
  same way.
- **A tab moves between a window's workspaces with its `TabController` and `TabID`**
  (`WindowWorkspacesCoordinator.moveTab`), so nothing restarts. Floats, Scratch and attention are keyed
  by the `TabID` and follow it. The tab drops its recipe and environment, its terminals take the new
  `zen.workspace` label, and a surface it starts later reads the workspace holding it then. Both
  workspaces are on one machine.
- **Every tab and workspace verb is a headless operation the chrome wraps.** `openTab`,
  `appendWorkspace` and `removeTab` create, start or end without moving the view, and the
  chords and the control socket call the same one. The chrome's wrapper closes the modal and
  the float, then selects, activates or remounts. A new tab is appended behind the active one
  (`TabList.append`), started unmounted, and laid out at the mounted canvas's frame, with
  `TerminalSurfaceConfig.backingScale` standing in for the window it does not have yet, so its
  programs start on the grid they will mount into rather than libghostty's default. `view` lays
  each unmounted tab out again before it reads the tab's `TabController.geometry()`, so a hidden
  tab's sizes follow the window and the sidebar, and its programs get that grid then. Focus
  moving inside a tab that is not active is not the user's, so it cancels nothing.
  Pane verbs take a token: `PaneCanvasController.split(token:axis:command:)` and
  `close(token:)` leave focus on the pane that had it, and put back the keyboard focus the
  rebuild drops.
- **A pane `zen pane run` started carries a `PaneRecord`** (name, parent token)
  per leaf in `PaneCanvasController`, beside its surface and not in `AgentRoster`, so it
  outlives the agent leaving the roster. `zen` starts the terminal on its machine's server with
  its labels and the caller as its parent, so the server's parent tree holds the child and the
  server notes the parent when the child stops, blocks or exits. The app reads a pane's name and
  parent only from the labels, never from the server's parent field, and loads the record from
  them when it adopts the terminal. `pane.place` adopts it at once through `OrphanPlacer.place`,
  in the instance zen asked even while another shares the session, keeping the rechecks a full
  listing armed, as a float pane (`TabController.openFloatPane`), a tab, or a split beside the pane its
  `zen.place` label names. `zen` builds the launch script with `PaneLaunchScript`: the command
  runs bare, so each of its jobs leads its own foreground group, and the OSC 133 `D` mark follows
  it inline. Under sh, bash, zsh, dash and ksh a guarded `__zen_mark` prints it once, and a
  builtin `exit` still reports through an exit hook: `zshexit_functions` in zsh, an `EXIT` trap
  chained onto the existing one in bash, an sh that is bash, and ksh. dash shows its traps only
  to itself, not to a `$(trap)`, so it marks inline only. Without `--keep` the script ends with
  the command, so its exit ends the terminal and the app closes the pane. Under nu, elvish,
  xonsh, pwsh, ion and rc, which reject sh syntax, `/bin/sh -l -i` reads the script, then `exec`s
  that shell after restaging its integration's `XDG_DATA_DIRS`, and nu's `use ghostty`, as
  `ShellIntegrationLaunch.reexec` writes it. The command sees the `PATH` that sh's login files
  set, never one that shell's own config sets. Every other shell reads the script itself.
  A kept Bash run recreates the Bash integration from `GHOSTTY_RESOURCES_DIR` and passes the
  current `ENV` through `GHOSTTY_BASH_ENV` at exec. A Mac's `/bin/bash` execs plain.
  Every pane, drawer and float pane token a tab releases reaches its window (`onPaneTokensReleased`),
  which hands it to every window (`appWindows`), since a child sits wherever its `pane` put it.
  Each closes that token's children on the next main-queue turn, since the release lands
  mid-rebuild of a canvas that may hold a child. A child's own release cascades the same way.
  A page that stores its parent's address is left out, since a release can be a detach.
  Close stakes and confirmations count the children in every window first (`FamilyStakes`),
  including whether closing them empties the window or another one, whose window floats then
  count too. A worktree removal closes every window's
  tabs in it together, so each window counts only the children it holds. A float pane is
  reached only through its agent's row, so after an agent exits every window closes each float
  pane with no live agent at or above its parent (`AgentLineage.floatsOutlivingAgents`), on the next
  main-queue turn, without asking. A released token closes each float pane below it that is left with no
  agent above (`AgentLineage.floatsLosingAgents`), even under a docked pane that stays open, and close
  stakes count those floats first. `pane.get` drops a `parent` that `NavRegistry` no longer holds.
- **A workspace has no view.** The window mounts a tab's own canvas, so an inactive
  workspace costs nothing beyond an inactive tab.
- **Tab ids are minted by the window**, not by the workspace, so they stay unique across a
  window's workspaces. Notification identity and the attention store's residual key on
  `TabID` alone.
- **A lookup by `TabID` searches every workspace; iteration for the tab bar reads the
  active one.** A tab's callbacks keep firing while its workspace is in the background, so
  `workspace(of:)` and `controller(_:)` span them all. Reading the active workspace where
  a lookup belongs fails silently.
- **A tab leads with its focused pane's process chip.** `ProcessIcon` maps an agent by its
  own name, since some run under a runtime (`gemini` is `node`), and anything else by its
  argv[0] (the surface's `foreground`), or for a script by the first non-flag argument after
  its interpreter (`brew` runs as `bash`). A program whose arguments cannot be read (a setuid
  program) wears the shell chip, and its header names it by its OS name. A focused drawer does not
  change it, as it does not change the title. The title poll re-renders the tab bar when a
  tab's chip changes.
- **A tab reads what its focused pane reports**, by zenterm-core's `live_tab_name`: the terminal title,
  which ghostty's shell integration sets to the prompt path or the command line it runs, and a
  program may set itself. For an agent that reports OSC 7501 it is the task in that title
  (`reported_task`), when it names one. Otherwise a leading status
  glyph or `[ ! ] ` mark an agent adds is dropped, and a title that is a path, or a shell's
  `user@host:path`, reads as its folder, so a tab never shows a full path. With no title, the
  folder. The home folder reads as its own name, never a lone `~`.
  Rename Tab's `pinnedTitle` outranks all of it.
- **A pane's header says what runs there and where**, by zenterm-core's `pane_program` and
  `pane_header`: its process chip,
  its `zen pane run --name`, else the agent's own name, else its program, then its folder. A pane
  keeps its last local folder behind `ssh`, so there the header shows the folder a `user@host:path`
  title names, as written, else none. A tool float with a command reads as its float's title with
  no folder; a shell in Scratch shows its folder.
- **The names both apps show live in zenterm-core's `naming`.** The core compares scalars and a Mac
  folder can spell an accent in two, so `TerminalFacts.init(title:directory:foreground:agent:)`
  composes what the Mac hands it.
- **Inactive tabs and workspaces are detached but retained**, so shells keep running.
- **Closing the last tab closes its workspace, and the last workspace closes the window.** A
  close that takes the window with it confirms first, so the window never goes unannounced.
  `closeWorkspace` is the single path a workspace goes through: ⌘⌃W closes each of its tabs,
  background ones first so nothing it closes is mounted. Closing the active workspace prefers
  the next row on its machine, then the previous one there, before crossing machine sections.
- **A tab's right-click menu acts on that tab without selecting it** (`TabMenu`, opened by `TabBarView` at the
  pointer). It leaves out Move Tab To… with no other workspace on the machine, and Close Other Tabs on an only tab.
  `TabCloser` asks one question for all the tabs a close takes.
- **Window stack, back to front:** canvas, tool float, tab bar, dock and sidebar, toast
  stack, modal card. Toasts sit above floats so a toast about a float, such as a chord it blocks, stays
  visible; a card sits above toasts because it owns the keyboard. `closeModal()` in
  `select`/`addTab`/`closeTab` keeps a card from outliving its tab. An open modal is the window's
  `hoverCover`: every control ordered behind it shows no hover, apart from the owner's own
  suppression. A popover the card opens mounts on the content view, in front of the card, and keeps
  its hover.
- **Drawer dividers share the pane drag handle, not the pane tree.** `TabController` keeps
  each drawer's ratio across hide and show. A drag can grow the drawer only by the room
  the tiled panes have above their floors.
- **Hidden drawers are detached, not `isHidden`**: a 0x0 view resizes its PTY to zero
  columns and crashes TUIs.
- **Titles update on push**, re-read every 1.5s as a backstop that also polls drawer busy
  and agent exits, and lands a held idle that has no event left to push.
- **An agent's state is derived from the signals it already pushes.** Its own OSC 7501
  report (`TerminalProgramStatus`) outranks everything: `AgentStateEngine` maps it straight
  to a state (`done` is a turn end, `error` asks like `blocked`). The report's `msg` is
  the row's tooltip and the ask card's words, and its `title`, when it sends one, is the row's title.
  While a report is present, the screen-reading fallbacks below stand down; without one (a Claude that is older, or under tmux, which
  does not pass the query through), rules that are typed data in the repo, never
  configuration, decide:
  `AgentStateRule` (a state, a priority, a region, a `contains`/`regex` matcher nesting
  through `any`), `AgentRules` (what ships), `AgentStateEngine` (pure; highest matching
  priority wins, a tie keeps the first). The regions are the two pushed signals, `oscTitle`
  and `oscProgress`. **No match falls back to `idle`, never `blocked`**: a false alarm costs
  more than a quiet row, so an agent we ship no rules for reads idle and still gets working
  from OSC 9;4. Codex uses its title for state. Gemini uses its dynamic title and falls
  back to OSC 9;4 when the title has no state. Claude's title flickers to idle mid-turn while
  progress holds working, so without a report Claude's title supplies the row's message.
- **`AgentStateTracker` publishes transitions, not events.** It holds each agent's latest
  report, title and progress, and drops anything that does not move the derived state, because
  Codex's title changes on every spinner frame and its blocked title blinks. A
  working-to-idle fall that no rule explains is held briefly, because that is the shape a
  dropped spinner frame takes, and settles on its own timer since the agent then goes
  quiet; a rule that positively says idle is published at once. An agent's tracked state
  goes when it exits, so the next program in that pane starts clean.
- **Attention has one owner per window**, `AttentionStore`, keyed by `SurfaceID` across
  panes, drawers and floats. Each surface latches a `SurfaceAttention` beside a `seen`
  flag, and one ranked fold (`rollup`) is both the priority rule and the rollup at every
  level: surface, tab, workspace, window. A new level is a call, not a new concept, and
  the workspace level is that call: `state(tabs:)` takes the ids and the store learns
  nothing about workspaces.
  It reports each real change once, from the outermost call, and the window renders from
  that report, so no mutating path chooses its own render. A window float asks from the
  active tab; with no active tab its card files under `untabbedCardSlot`, a `TabID` never minted.
- **`seen` means on screen, not focused.** A pane is on screen while its tab is active in
  the active workspace, a drawer while that holds and it is open, a float or float pane
  while it is shown. Coming on screen, or the window becoming key over it,
  answers a surface and takes down the card it raised. A visit answers only what it puts
  on screen: a closed drawer or float keeps its latch and its card. Releasing an unseen
  surface folds its latch into a per-tab residual, so a closed pane does not unmark the
  tab it left; the next visit drops it.
- **An agent is blocked, done, working or idle** (`AttentionTone`). Its wait
  (`agentWait(of:)`) is an `ask` (blocked) or a `turnEnd` (done), and what answers it is the
  difference.
  - An **ask** (a `blocked` report or title, a notification, or a crash) latches regardless
    of pane focus and shows a banner when the app is in the background. A visit marks it
    seen. An OSC 7501 report answers when it leaves `blocked`. Without a report, Claude
    answers when its spinner title follows its `✳` prompt title, and Codex and Gemini answer
    when their title leaves the blocked state. A working transition can also answer any
    of these three agents. Typing in the pane answers agents that do not report their
    answer. For Gemini, typing can answer a notification if its title does not say
    `blocked`.
  - A **turn end** (a named agent's `working` falling) waits only if its surface is not
    seen. It latches the surface as well and raises the waiting card, with no banner.
    Looking at it, a new turn, typing or the agent exiting answers it. While it waits, `UnseenTurnEnds`
    keeps `zen.turn-unseen` on the pane's terminal, and releasing the pane leaves the label there. A relaunch
    that finds the label waits again, with no card, once the agent reports `idle` or `done`. Any other
    first report clears the label, as does the pane being seen by then. Another client of the server that
    clears the label answers the turn end here, as if the pane had been shown.
  - A turn ending answers an ask raised during it. A new turn takes down the card its
    surface raised.
- **`AgentRoster` says which surfaces run an agent**, per window: its name, where the name
  came from (`Source`, ranked so a stronger source renames, a weaker one never does, and a
  missing name yields to any real name), and what it last said. `identify` is the one way
  in. A launch whose program is a known or listed agent (`GeneralConfig.agents`, which holds the `ai` line's program too) joins at launch, idle included; any
  surface that sends an OSC 7501 report joins on it, named by its `app`, as does one that
  sends indeterminate OSC 9;4, an OSC 777 whose title names a known or listed agent as a
  whole token, and a title an agent's identification pattern recognises. Title patterns
  identify hand-launched Claude, Codex and Gemini, including panes that joined on progress. An OSC
  7501 name takes precedence over title and notification guesses. An agent
  leaves when its surface is released, when its command finishes, or when its busy reading falls (the program exited to the
  shell), once its wait is answered. Only a *fall* from busy counts: a surface polled
  before its program starts has not been busy yet. A fall settles one poll later, so the
  command's own result lands first and tells a crash from a clean exit. A named agent
  that exits non-zero, other than by SIGINT or SIGTERM, asks; any other exit, and any
  unnamed agent's, lands as a finished command.
  The Agents rows join it with `agentWait(of:)` and sort blocked, done, working, then idle.
  Blocked and done each sort oldest first, with ties in sidebar order. Pi and Antigravity report OSC 7501
  themselves, so they need no screen-reading state rules. A row's title is its 7501 title,
  else, until the agent exits, the task in its pane title, else its name. Claude, Codex and Antigravity title
  their pane with their task with or without a report (`AgentRules.taskTitle`: Claude's and Antigravity's without
  a status glyph, Codex's between its prompt and its folder). Any other agent's title counts once it
  reports OSC 7501 (zenterm-core's `reported_task`, which names no agent): the agent's name, program and folder and any path are
  dropped from either end. In a working title (`⠸ - Thinking - Fix login - grok`) the separator after the spinner
  is the only one that divides it, and the first segment is activity. The task of the last title with no spinner
  (`AgentStateTracker.restingTitle`) is shown while a working title still ends with it, whole or cut. The
  foreground program's own command line, which the shell titles the pane with, and a title with nothing left name no
  task. Never its message, which stays in the tooltip and follows the title in the accessibility label, and never a state word. Its second line is its workspace
  alone. It leads
  with its agent's process chip (`ProcessIcon.forAgent`: the robot for an agent with no mark or no
  name), so rows align.
  Its state reaches VoiceOver through the accessibility value.
- **What an agent knows about zen lives in the `zen` binary.** `ZenGuide` reads `cli/Sources/AgentSetup/Shared`: one
  short skill with the rules an agent must know before it acts, which Claude and Antigravity install and
  `zen guide skill` prints, and one guide per kind of work, which the skill sends an agent to. `zen help` owns syntax.
  What differs by agent goes in `AgentContext`, never in a copy of the skill. Pi installs an extension and no skill.
  `/zen-start` is a second skill for Claude and Antigravity and a command in Pi's extension. Each one only sends the
  agent to `zen guide start`, which holds the lesson.
- **Page templates ship in the same bundle.** `cli/Sources/AgentSetup/Pages` holds a folder for each `PageTemplate`
  (`tracker`, `spec`, `designs`, `phone`, `blank`), the `kit` they share and the Markdown renderer. `zen page new`
  copies a template and the kit into a new folder, and the renderer into its `vendor` for a template that draws Markdown.
  A name puts the folder among the workspace's [kept pages](#kept-pages), and a path puts it there. It
  finds the bundle as `zen guide` does, so it works in the app and beside a Linux `zen`. A template is a starting
  point the agent changes. `zen guide show` says which to pick, and each template's `RECIPE.md` says what to edit.
- **Managed agent integrations share one setup pipeline.** `AgentSetup` parameterizes
  `ManagedAgent` (`claude`, `pi`, `agy`) by owned files, edit policy
  and optional JSON hook registration (`HookRegistration`). Each integration tracks
  ownership with shipped SHA-256 digests (`shipped-digests.txt`) and a build stamp so auto-updates
  never overwrite local edits or downgrade a newer build. An install that lacks a file added since reads as outdated, and
  one whose file the user removed reads as edited. For a hook, its missing settings entry tells them apart. For a skill,
  `ManagedAgent.OwnedFile.skillMention` does: a phrase the zen skill gained in the same build, which an older install's
  skill lacks. Claude's stamp leaves added files out, so an older build still recognizes the install. Pi's setup also
  removes the skill earlier builds
  installed (`ManagedAgent.retiredSkillPath`), once the extension and stamp are in place and only when its digest
  shipped. It keeps an edited or linked one, which reads as `.conflict` beside a current extension.
  `AgentCodeSetup`, `AgentSetupOffer`,
  `AgentSetupToasts` and `SettingsAgentsSection` drive Settings rows, once-per-launch offers and
  silent updates for untouched outdated installs across all three agents. In `zen`, `AgentLauncher`
  puts the folder `zen` runs from first on `PATH` and replaces `zen` with the agent for `zen agy` and
  `zen lesson`.
  `zen setup <agent> --keep-edits` applies the same rule from the CLI: it installs a missing or
  untouched outdated integration, skips an edited, newer or current one with a line saying why,
  and exits 0 when it skips. Without the flag, the command replaces an untouched copy from any
  build. Nothing that runs on its own does, so two builds never replace each other's copies in turn.
  Onboarding's Agents step reads each agent's state every time it opens. It stages its choices in
  `AgentOptIn` and applies them on Continue through
  `AgentSetup.installIfMissing`, which rechecks the state and installs in one pass on `AgentCodeSetup`'s queue. It installs
  only where nothing is set up, or on a retry finishes its own install that stopped partway, and leaves every other
  state alone.
  `AgentOptIn.Setup` is what it calls, so the debug preview runs on an in-memory one.
  `AgentSetupOffer` ignores starts during onboarding. A check in flight can report an update
  or failure after dismissal but cannot revive a setup prompt.
- **The Agents list is an agent queue: only agents are top-level, and it lists only what an
  agent owns.** `AgentFamilies` reads each row's `PaneRecord` parent and climbs through every
  live pane, rows or not (an agent, a shell or a program), to the topmost agent. A child lists
  under the nearest agent above it, one level deeper than that agent, so a helper's processes and
  helpers sit under the helper; a shell between them adds no level. A child is a one-line row
  (`ListRow.Nesting.underTitle`, one step per level): a helper agent leads with its
  agent's chip and shows its own state; a process leads with its program's chip, read the way a
  tab's is, and shows none. The title poll re-renders the list when a process row's chip changes,
  since a pane that is not its tab's focused one changes no tab chip. A process row is a parented pane with no agent,
  listed until its pane closes or its program finishes: every `zen pane run` program reports an
  OSC 133 `D` mark, so a kept one that ends between polls still
  leaves, and a busy reading falling (`BusyFallWatch`, the roster's rule) is the backstop;
  a parented pane whose agent left is never one. A float pane is the exception to both: its row
  is the only way to open it, so it lists while it is open. A pane with no agent above it is not listed, so
  a process run from a plain shell, or one with no agent left anywhere above it, has no row.
  Ownership passes through any open pane, so a process under a helper whose agent left still
  lists under the agent above that helper. A helper whose agent is gone lists top-level as an agent. A family sorts by its most
  urgent member. The agent picker (⌘⇧O) shows these same items, re-read on every render while it is open, grouped
  under each family head's place in sidebar order. Once a second machine exists, each place's header and search
  name carry its machine, joined as `AgentGroups.placeTitle` joins the ungrouped Agents rows. ↵ is the row's jump,
  except it never hides a shown float. The Close Pane shortcut ends the selected agent through
  `requestClose(agent:over:)`, the sidebar's Close with its confirm over the picker, and the picker stays open.
  The confirm leaves when its agent does.
  An agent in a drawer or a tool float cannot close. `zen action close_pane` does nothing there
  (`ModalKind.ignoresFromZen`).
  It opens on the first blocked agent on a connected machine, then the first done agent on a connected
  machine, then the first other row. It skips the pane you opened it from, which can be a float the picker
  puts away, unless no other row exists.
  A query selects the first row that matches it, never a row kept only because it sits above a match.
- **The Agents list groups families by machine, in sidebar order.** `AgentGroups` buckets each
  family by its head's machine and keeps urgency order inside a bucket. Once a second machine
  exists, each bucket sits in a `SidebarMachineSection` under the machine's faint name, and it
  folds apart from that machine's workspaces (`SidebarFolds.agents`). The Agents caption's filter
  (`SidebarFilterMenu`) has a Status section with a check per `AttentionTone` and a Processes
  section with Agent Processes, each under its header and split by a `ListPopover.Row.sectionDivider`, and
  once a second machine exists, a View section with Group by Machine. Unchecked, the list drops its machine
  sections for one urgency-ordered list. An agent row's second line is its workspace, then its machine
  in that list, and nothing else. The
  state checks are the sidebar's own state (`AgentGroups.filtered`): a row shows when its state is
  checked, a shown row whose starter is hidden moves under its nearest shown starter or stands alone
  as an agent, and a process with no shown starter hides. A filter that hides every row shows a note
  in their place. Agent Processes writes the `agent-processes` setting and reloads the config at
  once, so the next click reads what this one wrote.
- **Only an agent's OSC 777 can ask.** A notification from a surface that is not in the
  roster, and whose title names no known or listed agent, lands like a finished
  command: `completed`, no banner, no row, and never over a tab that is already waiting.
  An agent's notification goes through `AgentRules.notificationKind`. Codex's, and that of
  any agent with a 7501 report, carries no state: Codex's arrives before its title says what
  it wants, and Claude's seconds after its report did, so an ask answered in that gap would
  ask again. The move into Codex's Action Required title raises the banner and, unless
  `attention-toast` is off, the waiting card instead, once per ask. Such a notification only
  banners over a turn end still unseen, and lends its words to a row that has no report.
  Without a report, Claude's idle prompt is a turn end arriving a minute late: it only
  banners over a turn end still unseen, and changes nothing once the turn was seen. It asks
  only from a Claude that reports no progress, since Claude clears its progress at launch
  and none means progress is off. Every other agent notification asks.
- **A tab shows what its agents' rows show, except idle.** An Agents row shows every agent
  state, an idle `StateDot` included, and a tab reads the same items, after them, so the two
  change together: a blocked or done `StateDot` or a `working` `Spinner` in its close slot,
  and nothing when idle. A tab with several agents shows blocked over done over working; a
  tab with no agent shows nothing.
  A sidebar workspace or worktree row shows only a wait: a blocked or done `StateDot`, blocked over
  done, from the agents in its own tabs and floats (`SidebarAgentItem.waitingStates`). The Agents
  filter does not change it, an offline machine's rows show none, and the row's hover ＋ takes its
  place. The store latches an unseen ask
  on its surface for the count other windows read, so an ask answered while unseen counts
  until you look, and a closed pane's ask folds into its tab's residual. A finished command latches `completed`
  for its card and draws no dot. A toolbar button's dot says only that its drawer or float
  is running or live in the background.
- **Background command completion:** OSC 133 `COMMAND_FINISHED` over a threshold in a
  background tab records `completed` and, unless `completion-toast` is off, raises one
  card; the rank keeps it under a waiting agent. A notification no agent sent does the
  same, with its own words.
- Notification identity is `(windowID, tabID)`; `TabID` is per window. `AttentionCenter`
  records how many unseen asks each window holds on connected machines, and answers nothing else. Only the
  Next Waiting Agent toast reads it, to say an agent waits in another window when none waits in this one.
  Next Waiting Agent cycles through blocked agents before done agents, keeping list order within each state.
- `tearDown()` is idempotent, the single close path, and cancels pending confirms and
  keybind capture (a stranded capture swallows every key app-wide).

## Chrome

| Surface | Owner | Scope |
|---|---|---|
| Bottom and right drawers | `TabController` | per tab |
| Focus Mode (internally `zoom`) | `TabController` + `PaneCanvasController` | per tab |
| Fill Screen | `WindowController` | per window |
| Sidebar | `SidebarController` | per window |
| Tool floats | `ToolFloatController` | per window (Scratch per tab) |
| Settings, palette, workspace and agent pickers | `WindowFormsCoordinator` | per window |
| Move Pane To and Move Tab To pickers | `MovePickers` | per window |
| Toasts | `ToastPresenter` | per window |
| Close and quit confirms | `WindowFormsCoordinator.confirmCard` | per window |
| Terminal font size | `SessionFontSize` | per app |

- **Drawers are tiled.** Sizes are multiplier constraints at `.defaultHigh`. A drawer
  slides in at its final size while the canvas resizes, so the terminal reflows once.
- **Focus Mode blocks split, resize, move, flip, equalize, pane cycle and nav with a toast,** and the header hides the
  split buttons. Nav left is the exception: it reaches the docked sidebar, as `focus_sidebar` does, and
  keeps Focus Mode on, so returning lands on the zoomed panel. A drawer toggle brings that drawer into
  Focus Mode, opening it if closed, since a drawer behind the zoom looks closed; only the zoomed
  drawer's own toggle (or its Hide Drawer button) ends Focus Mode and hides it.
- **The sidebar owns the canvas's leading edge.** The canvas and tool floats start from
  `SidebarController.canvasLeadingAnchor`, and the tab bar starts from the collapsed
  lead's trailing edge; modals and toasts stay window-wide. Canvases mount in a host that
  runs from the sidebar's edge to the tab bar's. While a canvas slides, the host's mask
  (`EdgeFade`) keeps it opaque to that edge and fades it out just past it, under the chrome;
  resting content is never faded, so nothing jumps when the mask lifts.
  `TabBarPlacement` pins the tab bar and dock under or over that host (`tab-bar-position`), and owns the
  area floats, modals and toasts take, so nothing else asks which side the bar is on to place a view.
  Docking slides through `Motion.drawerSlide`, the drawers' path, holding the active
  tab's grids so they reflow once. Rows read the window's workspaces,
  never a copy. A new window opens the way the last toggle left one, for the launch only.
  The keyboard enters only through `focus_sidebar`, which brings a collapsed sidebar up
  first, and through nav with no neighbor to the left (`TabController.focusPastLeftEdge`)
  from the active tab, so panes, drawers and the nvim navigator all reach it.
  ↵ activates a row as a click does. Rows take focus from the keyboard only
  (`NavRow.takeKeyboardFocus`): AppKit promotes any clicked view that accepts.
  A right-click or ⌃-click opens the row's `RowMenu`, a `ListPopover` that never switches
  workspaces. Space opens it on the focused row. Focus stays where it was, and the menu holds the
  keyboard (`RowMenu.takesKey`) until it closes.
- **A sidebar menu acts on what it was opened from**, whichever workspace is active.
  `SidebarEntry` decides a row's `SidebarRowAction`s and `SidebarRowActions` runs them. A worktree
  adds Remove Worktree…, and a closed parent has no rename or close. What needs a folder or an entry
  on this Mac is left out for another machine, whose Copy Path copies that machine's path. A
  right-click on the collapsed lead opens the active workspace's menu.
  Every Agents row has Close, drawers, Scratch and hidden tool floats included. A pane or Scratch takes
  `confirmClosing`, the close-stakes confirm ⌘W uses. A tool float asks first while its program runs,
  then ends through `ToolFloatController.end`. An agent in a float pane has Dock Float,
  shown or hidden, unless the float runs on another machine than its workspace.
  A machine's heading and its tile share one `MachineMenu`: the action its state offers, New
  Workspace, and Edit Machine…, which opens Settings on that machine's form. A machine Settings does
  not list has no Edit Machine…, and the one Workspaces section has no menu.
- **Collapsed, the sidebar still reveals from the window's leading edge.**
  `SidebarEdgeReveal` watches an 8pt strip there, measured from where a hand aiming at the
  edge comes to rest, and floats `SidebarColumn` as a card over the panes after a hold.
  Leaving puts it away after a grace; both delays run on the window's `MainClock`. Nothing resizes,
  and `isDocked` never moves, so the reveal is not a dock. Exit direction decides: running
  off the window's own edge is reaching for the card and keeps it, while leaving past it or
  through the top or bottom hides it. It is pinned by focus in the card, an open row menu or
  confirm, or `peek_sidebar` having opened it (`SidebarController.togglePeek`, the same
  `reveal()` without the keyboard), and suppressed by a modal, a tool float, a window that is not key, a held
  mouse button, or the collapsed lead's open list or menu. Suppression has to be explicit because tracking is geometric, not
  hit-tested.
  **Two toggles exist.** The card carries one and the window keeps one for the collapsed
  sidebar, because the card's rides in and out with it while the window's holds its spot
  through a dock slide. They are only ever swapped while the card covers that corner, and
  docked they resolve to the same frame. With the tab bar at the top they sit apart: the card's is in
  `SidebarView`'s strip beside Settings and rides with the rows, and the window's follows the window
  buttons and fades with a dock slide.
  **A window too narrow for the docked sidebar cannot dock** (`SidebarController.canDock`): it
  needs `minimumDockableWidth`, the window's own minimum plus the sidebar's, and room for the
  active tab's panes at their floors beside the sidebar. There the toggle floats the card instead,
  and a resize drag, or a restored frame, that takes the window below it while docked makes the
  sidebar yield to collapsed without changing `SidebarDockMemory`, so the drag carries on down to
  the panes' floor. Growing the window never redocks it. ⌃⌘S always collapses a docked sidebar,
  and docks a collapsed one where the window can dock and floats it where it cannot.
- **With one machine the sidebar is one Workspaces section.** With more and machine tiles enabled,
  the window's tiles scope its workspace and agent rows, and its workspace shortcuts, to one machine.
  `MachineSwitcher` shows the workspace last used there, else the first in order, else the empty state.
  A picked machine with nothing open shows one muted line in place of its rows.
  All leaves the terminal as it is. Activating a workspace on another machine moves the tile with it,
  unless the tile is All. The scope follows the machine id through renames and returns to All if the
  machine disappears or goes offline. Agent families stay with their starter. A machine's display
  name and icon live on this Mac by id, apart from the name the server uses.
  This Mac defaults to its host name up to the first dot.
- **All gives each machine a `SidebarMachineSection`** captioned with its display name.
  A chevron folds a section, on the spring, to its caption and the active workspace's row, or the
  caption alone when the active workspace is elsewhere. Folded rows leave the arrow walk and
  numbered workspace shortcuts, and an active row pinned inside a folded section carries no shortcut.
  `SidebarFolds` remembers folds on this Mac by machine id, so every window follows and a renamed
  machine stays folded. A machine the server has not listed, or any section with no workspaces, has
  no chevron and is never folded; opening a workspace restores its chevron and remembered fold. Each section has its own add button. Another
  machine's shows while that machine is connected and its layout is one this app writes, and opens
  a workspace on it in its home folder. A machine that is not connected shows its state in that slot
  instead (`SidebarSectionItem.trailing`): a `Spinner` while connecting, else an `IconButton` that runs
  the palette's `MachineAction.offered` (Reconnect, Log In or Update). A machine `LayoutSync.newerLayouts` holds shows one
  row asking to update the app, below any of its workspaces still open from before. Another
  machine's closed parent is a label over its worktrees: no hover, no focus, no collapsed-picker row.
  The selection fill snaps instead of sliding when either end is in a folded section. A machine that is unreachable, needs login
  or needs update dims its rows to faint ink.
  Its section folds without changing the remembered fold, and an unfold by hand there lasts until
  the machine's state changes. The window's split, new tab, rename, move and close on its workspaces
  are refused by `OfflineMachineGate` with a toast whose title names the refused action
  (`OfflineMachineGate.Action`) and whose message names the machine. A close confirm or a rename
  checks again when it is accepted. A drawer is refused only when opening it would start a terminal. The `zen` control verbs are not gated.
  In All, a Workspaces caption heads the sections, whose captions turn faint
  under it. A workspace row shows no
  branch; a worktree row is named for its branch.
- **Collapsed, the workspace name that leads the tab bar switches workspaces.**
  `CollapsedSidebarLead` is a `PopoverPicker` whose frame is the name's box, so the toggle and
  update button beside it keep their clicks. Its list is the sidebar's own rows, from the
  `SidebarRowItem`s the sidebar renders, with another machine's closed rows left out since they are labels. Once a
  second machine exists, each machine's rows sit under its caption in sidebar order, and a query drops the caption
  of a machine with no match. The current row carries ⌘P's Current suffix. A choice goes through the sidebar's `onActivate`, and closing the
  list hands focus back to the pane. While the list is open
  the pane reports unfocused, as it does while the sidebar holds focus. Docking or a reveal
  closes it.
- **Fill Screen** is a maximize, not native fullscreen.
- **The window buttons are the titlebar's own, placed over a strip at the top of
  `SidebarView`** with the close button on the heading's leading edge, so no header row is
  reserved and everything starts one window gutter from the top. `SidebarController`
  moves them with the column (`moveWindowButtons`), sliding and fading with docking, the
  hover card and collapsing. AppKit puts them back on a resize, a title change, a hide, an
  alpha change, a fullscreen exit and a deminiaturize, so `HostWindow` places them again
  after each. The Settings button sits at the strip's trailing edge, in `SidebarView`, so it
  slides with the rows. `window-chrome = false` hides both and closes the strip, and the Workspaces caption then centers on
  the first pane header's line. The sidebar's toggle, docked or on the window, centers on the rows' chips.
  With the tab bar at the top the bar centers on that strip, so the buttons show whatever `window-chrome` says
  (`GeneralConfig.showsWindowButtons`), and stay put while the sidebar is collapsed. A tab chip there sits in
  the titlebar, so `HostWindow` covers it as it does a pane card (`TitlebarCovered`), or a drag would move the window.
- **Tool floats are window-level** because a surface is one `NSView`. `ToolFloatController`
  reaches the active tab through closures. `ToolFloat.Scope.tab` floats are filed under
  `tabID/id` and shut down with their tab; Scratch is the only one. The dock slides with docking,
  and stays while the sidebar is collapsed because it holds the sidebar's toggle.
- **A float pane is a tab's pane shown in the float slot.** `PaneFloats` owns it the way the tab
  owns a drawer: token, `$ZEN_PANE`, record, exit report and close all go through the tab, and
  `PaneHandle.location` tells it from a split or a drawer. `ToolFloatController` only shows it
  (`showPane`, with Scratch's card and no spec): hiding or another float opening keeps it running,
  `prune` skips it, and its tab ends it. Its presentation events reach the slot through
  `PaneFloats.presenter`, whose own guard drops a hidden one's. It runs hidden, started at the
  card's size (`ToolFloat.paneContentSize`), since a view never in a window has no frame
  to size its grid by. `WindowController.focus(_:in:)` shows it, so `pane.focus`, a card's Switch and a jump to
  a waiting agent reveal its tab and show it, and while shown it is the window's focused surface.
  Its Agents row toggles it instead (`toggleAgentRow`). `close_pane` over any shown float hides
  it, so ending one takes its program exiting, `zen pane close` or the row menu's Close.
  A tab's close confirmation names a running one that is hidden.
- **Dock turns a float pane into a tiled pane.** `FloatDock` asks the terminal's server to
  let it outlive its parent (`TerminalServer.outliveParent`: `terminal.outlive_parent`, then the
  `zen.outlive-parent` label) before anything in the app changes, so a refusal leaves the float as
  it was. `ParentCall` counts a lost answer as done only when the terminal's own `die_with_parent` shows it, the label is resent until it
  lands while the pane is open, and a float refused after the call is set back. A float on another machine than its workspace, and a tab in Focus Mode or with no room at
  `PaneFloor`, are refused before that call. `TabController.dock` then hands the float's live
  surface to the tree: `PaneFloats.release` gives a `PaneInTransit` and
  `PaneCanvasController.receive` places it at `PaneSlot.rootEnd`. Nothing is released and nothing
  reattaches, so the pane keeps its token and its `SurfaceID`, and with them its attention, its
  Agents row and its own children. The Dock Float command acts only on the float
  pane that is showing, and an Agents row's item on that row's. The command palette hides a float to open, so it does not list the command: a float pane's header has
  a Dock button (`PaneHeader.Control.dock`), and the command takes a shortcut in Settings.
- **A pane moves back to its parent agent's float as a pane move**, `PaneMove.Destination.float`.
  `PaneFloatMove` decides whether the parent is open here with an agent at or above it, and which tab
  holds the float. `WindowWorkspacesCoordinator.movePaneToFloat` asks the terminal's server to end it
  with its parent (`TerminalServer.endWithParent`: `terminal.end_with_parent`, then the label's removal)
  and decides again before it runs `movePane`. A move refused then sets the pane back to outlive its
  parent. On another Mac that applies the layout, `PaneInTransit.moved(toFloat:)` gives the record the
  same `outlivesParent`, for a dock and for a move to a float.
- **Every silent no-op is a toast**, throttled at 3s per kind because held chords repeat.
- **A surface stating current state is retracted when the cause clears.**
- **A toast never takes the keyboard.** Its buttons answer clicks only;
  `dismiss_toast` and `dismiss_all_toasts` exist for the keyboard.
- **Every toast and card shares one stack** (`ToastPile`), folded so the newest card shows. A
  click, or Show More under it on hover, unfolds it into a list; a click outside, Show Less, or one card
  left folds it. Clear beside the toggle dismisses every toast that has a close. A toast counts
  down only while it shows in the folded stack with the pointer off it, and every pause restarts a
  whole duration. A list that reaches the
  panes' floor scrolls, with no scroller, inside a viewport that passes through every click missing a card.
- **A toast that offers an action stays until it is answered.** Only an attention or completion
  card under `auto` counts down with its actions. A toast's actions are text links and it never
  takes focus.
- **A toast's copy and actions come from a static factory on its owner** (`WindowController+Toasts`
  for the window's), never a literal at the call site. `GalleryToasts` builds the Component
  Gallery's toast sections from the same factories, so a new toast adds itself there too.

### The interaction language

New modal surfaces compose the existing primitives.

- **Primitives:** `AppButton` (variants `primary`, `secondary`, `muted`, `destructive`,
  `link`, `quietLink` for a dismissing link beside another; text or a symbol, never a keycap),
  `SegmentedControl`, `FieldBox` + `LabeledField`, `ModalHeader` and `ModalActionBar` for a modal's
  title row and button row, `CardChrome.swift`
  for card chrome and scrolling, `ModalShell` for a centred card over a backdrop, or one pinned where it would center at full height (Esc goes
  back one step, a click outside closes the stack; a form whose inputs differ from its opening
  snapshot asks first, and its Cancel button never asks), `FormCard` for forms (body scrolls, footer pinned,
  capped at `FormCard.maxHeight`; the workspace form takes its own taller cap).
- **Palette panels provide content only.** The command palette, workspace picker, agent picker and move picker
  subclass `PaletteOverlay` and supply `numberOfRows`, `makeRow`, `rowIdentity`, `isSelectable`,
  `updateRow` (what a reused row shows that its identity does not hold), `applyFilter`, `activate`,
  `returnAction`, `shortcutHints`, `toggleFold(at:)` (Tab, true where the panel takes it), `offersActions`, `menuTitle`, `menuGroups`,
  `emptyText(for:)` (the empty state's words for the current query, the init's text by default). Rows are
  `SelectableRowView`, headers `PaletteSectionHeader`. The shell owns width, max height, row
  height, position, the search field, the bar and the empty state, and no panel overrides them, so
  every panel opens at the same spot and size. A panel opened over another one takes its place in
  one frame (`presentModal`, `takePlace(of:)`). The keyboard never returns to the pane
  between them. The shell keeps the card still while
  `PaletteTransition` dissolves the replaced panel's contents inside the new card. The replaced panel itself
  is released at once, so none of its callbacks run.
  The shell also owns the actions menu, a `RowMenu` for the selected row. ⌘K and a click on the bar's Actions open it above
  the bar. A right-click or ⌃-click selects the row it lands on and opens the menu at the pointer. A panel that
  returns true from `offersActions` claims `PaletteOverlay.actionsChord` while it is open, and the bar shows
  Actions where `menuGroups` holds more than Return's item. The search field keeps the keyboard
  (`RowMenu(takesKeyboard: false)`), and its ↑/↓ and ↵ drive the open menu. The menu anchors to the footer wherever it opened, because a reload replaces hint views and rows. A reload
  keeps the menu while its row stays selected (`reselect`), opens it again in the same place when the row's items changed, and
  closes it when only Return's item is left. Typing, a theme or keymap reload, or the panel closing closes it,
  and so does `closeActionsMenu()`, which a panel calls before a shortcut acts on its row.
  `presentConfirm(_:onConfirm:)` shows a confirm over the panel, keeps the menu shut under it, and returns the
  keyboard to its search field.
  The command palette's Change Shortcut… opens a `ShortcutRecorder` above the bar
  (`PaletteOverlay.actionsPlacement`), pinned to the footer. A reload while it records keeps the command
  selected, found by its action. The palette ends the recording however it goes away, because every window shares one `KeybindCapturing`
  and an armed one takes every key.
  A row's qualifier (the picker's Current, an agent's name) goes right after
  its title in `ListRow.Content.titleSuffix`; the trailing column holds only branch, category and
  shortcut.
- **Forms share one scaffold.** `FormValidation` collects each field's message through
  `LabeledField.setMessage` and focuses the first invalid field on submit.
  `ModalShell.submitButton` is the primary button, bound to ⌘Return. A failed submit
  or delete (a config write, git, the browser) shows in a `FormErrorLabel` above the action
  bar, never a toast.
- **Popovers:** `ListPopover` is every anchored list (dropdowns, the collapsed lead, `SuggestionList` under a `SuggestionField`, `AddressPicker` under a page's header, `RowMenu` on a sidebar row, a tab
  or in a palette, the icon grid). A list grows to 500 points or the room beside its anchor, whichever is less, and never
  below 260; `growsToRoom` takes all the room. It owns its dismissal: a local event monitor closes it on Esc
  or a click outside the card, and when the window resizes, resigns key or closes. A `RowMenu` also closes when its anchor leaves the window or a modal covers it. A click
  outside still lands, except on a toggle's own anchor (`anchorToggles`), where it would reopen
  the list. Esc during input-method composition is left to the marked text. Owners only hear
  `onSelfClose`; `absorbsEscape` lets a typed query take the first Esc. It opens and closes
  through `Motion.springScaleFade`. It sits beside its anchor, above its trailing edge at a fixed width
  (`Placement.aboveTrailing`), or at a point in the window (`Placement.atPointer`), where it fits its widest row
  between 180 and 320 points, opens down and right, and flips or shifts to stay inside the window. A picker that opens one (`Dropdown`, `CheckboxDropdown`, the
  collapsed lead, `IconPickerField`) is a `PickerAnchor`, which owns the closed control, its focus and
  the keys it takes while closed. `PopoverPicker` adds the filterable list, whose query, rows and
  highlight are a `PickerList`. The icon grid's highlight is an `IconGrid`.
- **Secondary click:** a right-click or ⌃-click on a `ControlView` calls `onSecondaryClick` with the pointer's
  position in the window. With no handler a right-click climbs to the view around the control and a ⌃-click is a
  click. A subclass that overrides `mouseDown` returns early when `takesSecondaryClick(_:)` is true.
- **Pane menus:** a right-click on a terminal opens `TerminalMenu`, and one on a pane's header opens the header's
  menu (`PaneMenu.attach`), which moves no focus. A page's leads with `PageSurface.actions`. Both take their pane items from `PaneMenu`, which offers a
  control only while the header does and runs it through the header, so it acts on that pane. A terminal item
  focuses its pane again if focus moved while the menu was open.
- **Tool float menus:** a float's header takes its items from `PaneMenu.floatGroups`, led by a page's own items or a tool
  float's Edit Tool Float…. That menu closes when its float leaves the screen. A tool float's toolbar button opens
  `ToolFloatMenu`, which `ToolFloatActions` runs on the clicked float, shown or hidden. Hide from Toolbar writes only the
  `toolbar:` field of that float's line (`ConfigWriter.setField`). A running float keeps its button until it ends.
  An open card has no button menu beside it, and Edit asks before it ends a busy float that hiding ends.
- **Keyboard model:** ↑/↓ between rows, ←/→ within a row, Return advances, ⌘Return
  submits, Esc cancels. A card with a single field (rename) submits on Return. Every card is fully
  operable without a mouse.
- **Every confirm is a `ConfirmCard`**, its copy a `ConfirmPrompt` from one factory per
  confirm, which the dev gallery renders too. The agent picker's Close confirms over the picker. Any other
  close or quit (`CloseWarning`) opens through
  `WindowFormsCoordinator.presentConfirm`, in the modal slot, and dies with the tab it answers. A
  tab, workspace or pane focus change cancels it, except a quit confirm or Close Window's
  (`ConfirmScope.window`). An agent can make that change unseen, so that confirm stays up and keeps
  the keyboard. A
  delete, removal or discard opens over its form through the `ConfirmSlot` every `ModalShell`
  owns; Cancel hands focus back to what held it before. A close or quit starts on its confirm
  button, so Return answers it; anything that cannot be undone starts with no button focused
  (`ConfirmPrompt.Start.unfocused`): Return does nothing and Tab reaches the buttons. Esc
  cancels both, and Space never activates a `destructive` `AppButton`.
- **Input focus** is driven from `becomeFirstResponder` and `controlTextDidEndEditing`;
  a field's `resignFirstResponder` never fires because the field editor is the responder.
- **Scrolling lists** are a `FadingScrollView` over a flipped document (`FlippedView`), and no
  horizontal `contentInsets`. `KeyboardFocus.reveal(_:among:)` scrolls to the selection,
  unanimated, padding only the arriving edge.
- **`Motion.swift` constants are an approved baseline.** Do not re-tune them quietly.
  Animation durations, on-screen lingers and hover intent live on `Motion`. Behavior
  debounces, polls, timeouts and a gesture's tuned delay stay with their owner, and a
  control's own loop period (a spinner step, a progress sweep) stays local to it.
- **Every `Spinner` steps on one shared clock.** One main-thread timer moves every spinning
  `Spinner` to its next dot together, and runs only while a spinner in a window spins, so a
  window redraws at the spinner's step rate however many spin. A Core Animation keyframe
  animation here redraws the window far more often than its keyframes change. Linux steps its
  spinners on one GLib timer the same way, and also stops it once a spinner's draw stops
  landing, as GTK draws nothing in a window the compositor hides. A GTK tick callback per
  spinner would wake the frame clock at the screen's rate.

## Key handling

**`KeyInterceptor` is an app-wide local `NSEvent` monitor** that resolves chords before
the responder chain. A control's own `keyDown` test can pass while the key never reaches
it.

`KeyInterceptor.route(_:)` order: an open `RowMenu` takes every `keyDown` in its window, app shortcuts included
(↑, ↓, Return and Esc drive it, a shortcut shown on one of its items runs that item, and the rest do nothing); capture mode consumes everything; `flagsChanged` fans out
and passes; a chord resolves; whatever is left goes to `modeHandler`, then the PTY.
`modeHandler` sits below chord routing so a mode never swallows ⌘T or the palette.

- **`flagsChanged` reaches every surface**, since mouse mods are per surface. Only one on
  screen in the key window takes a press; any takes the release it is owed.
- **`Route` has two ways of not consuming.** `passThrough`: nothing claimed it, a mode may.
  `deferToTerminal`: a chord matched and `passThroughGuard` handed it to the program
  (Ctrl-nav over nvim), so nothing else may touch it.
- **A mode declines ⌘ and ⌥ keys** it does not map, because menu equivalents (Copy,
  Quit) resolve after the monitor.
- **`GhosttyHostView.performKeyEquivalent`** reclaims Ctrl-Return and rewrites Ctrl-/ to
  Ctrl-_, and declines other ⌘/⌃ keys once so menus win.
- **zenterm-core's `keymap` parses chords and `keybind` lines and builds both apps' keymaps.**
  Its `Platform` value says which app a rule is for, because the two differ in defaults, in the
  keys they accept and in how they spell a chord. It is passed, never compiled in, so one test run
  covers both.
- **A key press makes no core call.** `LoadedConfig.keymap` is a Swift dictionary, and
  `KeyChord(event:)` reads tables loaded once.
- **A Mac chord folds a shifted glyph onto its base key only when Shift is set.** The fold
  table is US-only; a non-US layout can mislabel a chord but never invent one. Keys that
  type no character are named by keyCode (`KeyChord.namesByKeyCode`), and are words in a chord and in
  config (`home`, `backspace`) and glyphs in the app.
- **A command is defined in zenterm-core.** `CommandId` holds the commands a chord can run with no
  parameter, their config names and surfaces. `KeyAction` is what a chord runs: a command, a
  numbered one, or a float's id. `RegistryCommand` lists every command, the palette's own included.
  `CommandCatalog` adds the Mac's title and symbol.
- **`assemble_keymap`**: defaults, then float chords, then user keybinds, later
  winning. A user keybind moves its action, dropping its defaults. `= none` is a value:
  `KeymapOverrides` carries `binds` and `unbound` so `ConfigWriter` does not delete the
  line. One chord per action; increase font size is the exception (⌘= and ⌘+). The Mac's
  `ConfiguredKeymap` tells it which chords the menu holds and the layout can't type, then logs and
  reports what it ignored.
- **A verb a text field owns is served from the Edit menu, never the keymap.** Select
  All, Copy, Paste, Cut, Undo and Redo are nil-target menu items so a focused field takes
  them first. A view with its own selection model must answer `selectAll(_:)` itself.
- **`TextEditingChords`** lists chords a text view owns (⌘⇧↑/↓, ⌘⏎, ⌘⇧⏎) so the
  interceptor defers them while a text view is first responder.
- **macOS takes ⌘⌥D, ⌃⌘D, ⌘↑ and ⌘↓ first**; a chord bound there is dead while tests pass.
- **Chord conflicts** get one sticky card each (`KeymapConflict`,
  `ConfigApplier.surfaceConflicts`). Accept writes `= none` for the loser; Revert returns
  the winner to its defaults. A user float that takes a chord gets Accept only; one that
  loses it gets Revert only. Settings rows show the conflict but do not resolve it.
- **The modal gate** in `WindowController.handle(_:)` runs confirm, modal card, tool
  float, then dispatch. App-global
  chords bypass it in `AppDelegate.route`; a palette pick
  of one returns there through `onAppGlobalCommand`. The sidebar toggle passes through an
  open card, which stays open. A chord that opens another surface (the palette, the workspace
  picker, Settings, New Tool, a float) replaces the palette, picker or Settings, and
  does nothing over a form. A card is offered every other chord first
  (`ModalOverlay.handle`, how the workspace form takes the tab shortcuts, the workspace picker takes ⌥⏎ and ⌘⇧⌫, and the agent picker takes
  Close Pane) and swallows what it declines; a key it `owns` passes `passThroughGuard` to reach it as a key event
  (⌘↩ in the report, worktree, tool float and workspace forms, and the workspace form's ⌘L). A float raises a notice for pane commands and passes
  reading chords to its own buffer (`modeTarget`).
  A float closing or a program ending behind a card leaves the keyboard on the card (`isTabCovered`).
- **Picker chords go through `PickerChordGuard`** (⌥⏎, ⌘⇧⌫), because a bound chord is
  otherwise consumed app-wide and those keys belong to shells and TUIs. A focused sidebar
  row claims ⌥⏎ too.

**The nav socket** backs zen-navigator.nvim (`docs/nvim-navigator-protocol.md`).
`NavSocketServer` listens on `~/Library/Application Support/ZenTerm/nav.<flavor>.sock`,
exported as `$ZEN_SOCK`. `SocketFlavor` names the build, so a relaunch binds the path its
surviving shells hold and a dev build never shares the installed app's socket.
Failure is silent. `NavGuard.shouldPassThrough` passes Ctrl-nav only. An open tool float
also claims Ctrl-nav and gets no `$ZEN_PANE`. A float pane gets one, registered with no
navigation, so it stays live as a `parent`.

**The control socket** backs `zen` (`docs/control-protocol.md`). `ControlServer` listens on
`control.<flavor>.sock` beside the nav socket, exported as `$ZEN_CONTROL_SOCK` by
`PaneEnvironment` with the nav variables. Both servers sit on `SocketListener`, which owns
bind, the path, the stale sweep, the `0600` mode and the `getpeereid` check. It binds and
listens on `<prefix><pid>.bind`, then renames it onto the `.sock` path. The flavor's path
belongs to whoever holds the `flock` on `<prefix><flavor>.lock`, held for the listener's life
and dropped by the kernel on a crash, so a relaunch after a crash reclaims the path and the
second instance of a flavor takes `<prefix><pid>.sock`. The sweep removes a flavor's socket
only while holding its lock, and a pid-named one only when it refuses a connect. `stop`
unlinks only the file it bound, by device and inode. Both servers start before the first
window, whose panes are told the paths they took. `NavRegistry` mints above the highest token
stored under `HighestIssuedPaneToken.<flavor>`, and records its own there only while this
instance holds a flavor path, since a pid-path instance's tokens die with its socket. So a shell that reaches a
relaunched app with its old `$ZEN_PANE` gets its own reattached pane or `not_found`, never another pane. A
request decodes on the connection's thread, applies on main through `ControlResponder`,
and is written back from the connection's thread, so a client that stops reading never
stalls main. A command that reads off-main (`workspace.open` reading the workspaces file)
replies when the read lands, holding only its own connection. `ssh.askpass` can hold past `ControlWire.longestReplyWait`, so it takes its deadline through `ControlWire.answerWait`, which the server and `zen` both read, so neither end gives up before the other. The connection's thread checks for a hangup while it waits and drops the hold. A hangup is the write
side's EOF (`kqueue`), since a read EOF and `POLLHUP` both fire on a client's `shutdown(SHUT_WR)`.
`pane.place` answers once `OrphanPlacer` has placed the terminal, holding only its own connection.
`zen`'s pane verbs, `pane run` included, its waits and the notes a parent gets about its helpers are its machine's server's, so the app holds no drafts, marks or notes for them.
A token resolves to its window, tab and surface by walking the windows
(`ControlResponder.locate`), not through a second registry. `action` hands its keymap action
to `AppDelegate.route`, the path a reserved chord takes, so it meets the same app-global and
modal gates a keystroke does; only the keystroke-level pass-through guards are skipped, since
there is no key to pass through.

**The theme state file** backs zen-theme.nvim (`docs/nvim-theme-protocol.md`).
`ThemePublisher` writes `~/Library/Application Support/ZenTerm/theme.json` at launch and
on every theme change. It is a fixed path because a float launches with no environment.
Bundled themes carry an `nvim-colorscheme` key.

### Scroll mode

⌘⇧S. `ScrollModeController`, one per window, targets the `TerminalModeHost` that
`modeTarget` resolves (a shown float, else the focused panel) and does not follow focus.
`ModeChrome` hangs the header, find field and cursor off the host.

- `ScrollKeymap.key(for:pending:hasSelection:)` is a pure decode; counts and two-key
  commands arrive as `Pending`. Every key is consumed except unmapped ⌘ and ⌥ keys.
- **The cursor is a `TerminalGridMark`**, so it stays on its text through output, scrolling
  and reflow. Each key reads it once as a `TerminalGridPoint`. Entry seats it on a mouse
  selection's start, else the shell's cursor. A motion past the screen's edge scrolls the
  viewport to it; a viewport someone else moved pulls it onto the screen; a resize scrolls to it.
- **Motions walk cells** (`TerminalGridRow.cells`), so a wide character is one step and its
  spacer is never a column. A row's text ends at its last written cell. `{` and `}` stop at
  prompt rows when shell integration's marks show on the shell's row, the screen, or the rows
  walked, and at blank lines otherwise.
- **The selection is ghostty's.** `ScrollSelection` holds the kind and an anchor mark, and
  every move sets `grid.setSelection`, so it draws like a drag and ⌘F, ⌘E and ⌘C read it as
  one. `V` and `yy` widen to whole soft-wrapped lines. A pruned anchor drops the selection,
  and the mode clears its selection on exit.
- **The header's readout is `ScrollReadout`**, rebuilt from the cursor and selection marks on
  every refresh, so output that renumbers rows renumbers it too. A one-row selection counts
  the cells its grid row covers, a wide character once, with no text read. A copy's confirmation holds
  until the next key or cursor move, find's steps included.
- **`SELECTION_CHANGED` also fires for the mode's own sets.** Only a selection gone while
  the mode holds one means ghostty cleared it (a click, a screen clear or reset, the
  alternate screen), and that ends the mode.
- **The chrome draws the cursor and the yank pulse only.** `ScrollCursorView` fills the
  cell in the cursor color and draws the cell's glyph over it in the background color, from
  the theme's font at the session size, so it can differ from libghostty's glyph under
  font-thicken, fallback fonts and bold or italic cells. It reads `TerminalCellMetrics` at
  draw time and returns nil from `hitTest`. `GhosttyConfigWriter` emits `window-padding-x/y`
  so the grid origin cannot move on a pin bump.
- **Live output does not move the screen.** A report where the buffer grew by exactly the
  viewport's move is pulled back, once per visit, because libghostty then pins a viewport
  above the active area. The pull scrolls to the held row, never by a distance, because reports
  trail the terminal and a relative pull from a stale one overshoots. A report marked `resized` is a rewrap, not output. The flag rides in the
  report because a report queued before a resize is handled after it, so no size read on the
  main thread can classify it. Entry seeds the position from the grid so the first burst is held
  too.
- **Retractions:** the mode ends on pane focus change, float or card taking the keyboard,
  and window resign. Zoom refocuses with `focus(_:announces: false)` and must end the
  find field itself. The stand-down is lifted off the controller it was pushed at.

### Find

⌘F. **Searching is libghostty's**: matching, counts, selection and highlights.
`SearchController` owns the field, needle and keys. Binding actions go down (`search:`,
`navigate_search:`, `end_search`) and the `SEARCH_*` actions come back as
`TerminalSurfaceDelegate` search events.

- **The field takes the header's row.** A pane with headers off shows its header while
  find is open, which resizes the terminal like turning headers on does.
- **Keys follow the caret.** While the field has focus the mode handler claims nothing,
  and ⏎/⇧⏎ step (`FindField` reads Shift off `NSApp.currentEvent`). With the caret back
  in a live pane every key reaches the prompt. Only in scroll mode does
  `SearchController.key(for:)` take `n`/`N`/⏎/⇧⏎/Esc. `isEditing` tracks the field's
  focus, and the pane renders unfocused only while editing or in scroll mode.
- **⌘⇧S while editing hands off** (`enterScrollMode`): focus goes back to the pane and
  scroll mode starts on the match. From then on the field never outlives scroll mode:
  `WindowController.wireModes` ends search whenever scroll mode ends. Esc ends scroll
  mode only if search started it (`didStartScrollMode`), and restores the viewport only
  if search moved it (`didMoveViewport`) and the reader does not own the mode.
- **The first total selects the newest match**, once per needle, so the count always
  has an index, unless any match is already on screen. That check reads the viewport
  in one grid read with soft-wrapped rows joined, so a wrapped match counts.
- **The landing is the match's start**, a mark `SEARCH_SELECTED` carries, so rows the
  scrollback drops before main reads it cannot move it onto another copy of the needle. A
  step from the field keeps that mark for the hand-off. Whether
  the search moved the viewport is read from `grid.viewportTop`, not the scroll report,
  which lags by a frame.
- **Find wraps** (upstream).
- **One-line needles** (stepping and landing are per row).
- The count shows `total - selected`, so 1 is the topmost match.

## Config

Root is `$XDG_CONFIG_HOME/zen-term/` or `~/.config/zen-term/`: `config`, `workspaces`,
`theme`, `themes/<name>`. A fresh install writes nothing until the user saves a change in the app.

- **zenterm-core's `config` reads the file for both apps.** `parse_config` holds each setting's
  default, range and words, chosen by the `Platform` it is passed. It returns a `GeneralConfig` and
  the problems it found, and logs nothing. `configRange` gives a Settings stepper the same range.
- **`LoadedConfig` is what the Mac runs on:** the core's `GeneralConfig`, plus the floats, the keymap
  and the `ConfigWarning`s that need this Mac's keyboard, menu and folders. It crosses to the core
  once per read, so reading a setting makes no core call. `ConfigLog` writes the log lines.
- **Nothing here can crash the app.** Missing, unreadable, typo'd and out-of-range values
  fall back per key, log once, and collect a `ConfigWarning` shown on the owning
  Settings row and in a reload toast. The core words every problem both apps can have
  (`ConfigDiagnostic.words`). The Mac words the ones that name a command, a key glyph or a menu item.
- `docs/config/config` ships fully commented out; `ReferenceConfigTests` asserts it
  parses to `.builtIn`.
- **`ToolFloatCatalog.all` is `builtIns + LoadedConfig.current.floats`.** Scratch (⌘;)
  is the one built-in, one per tab. `scratch` is a reserved id, and its chord is edited on
  the Shortcuts card or in the palette. `ShortcutWriter` saves a config float's chord by replacing the `key:` field on its
  `float =` line, and every other command's to a `keybind =` line. A shortcut recorder names a command that holds a captured shortcut and Return takes it in the same config write; menu shortcuts, unwritable keys and config tool-float shortcuts remain refused.
- **`SessionFontSize.points`** is the running size, never persisted, bounded by
  `SessionFontSize.range`. It re-seeds inside `AppConfig.reload()` before the broadcast,
  only when `font-size` moved, and new surfaces are spawned with it.
- **Live reload works because call sites re-read** `GeneralConfig.current`, `LoadedConfig.current`
  and `Theme.current`. Built constraints and live surfaces are fixed up by
  `reapplyChromeLayout` and `applyAppearance`, a view that bakes in a shortcut by
  `reapplyKeymap`, and a pane's fill by `reapplyTerminalBehavior`. A surface's shell is
  fixed for its life.
- **A theme change recolors by walking the view tree.** `WindowController` calls
  `reapplyThemeTree()` on its content view once, and every `ThemeReapplying` view under it
  recolors without its parent listing it. No other change walks. Tab hosts that have left the
  window are extra roots. A child a parent removes and keeps
  recolors where the parent re-attaches it.
- **`AppConfig.reload()` order:** general config, then theme, then post
  `.configDidChange`. `AppConfig.loadAtLaunch()` does the first load; the statics are not
  lazy (see "Carbon and the main thread" in `docs/swift-conventions.md`).
- **The broadcast names what moved** (`ConfigChange`); no change set reads as `.all`.
  Gate on what a call chain reads, not what it is named after, and default to
  `.theme || .keymap`. `surfaceConfigDiagnostics()` stays ungated because it has its own
  delivery-aware gate. `ConfigApplierDifferentialTests` asserts the gated fan-out matches the
  ungated one.
- **The config-problems notice is replaced all-or-nothing** in
  `AppDelegate`, and retracted by `ConfigApplier`
  only when problems clear.
- **Launch announces config notices once a window exists.** With the server, the launch windows
  open after the layout load, so `AppDelegate.launchWindowsOpened` announces them then. A fresh
  window the late layout closes takes its notices with it, and
  `ConfigApplier.resurfaceConfigNotices` shows them again in the window that replaces it.
- **No file watcher.** Hand edits apply on ⌘⇧,.
- **Settings owns one mounted page.** `SettingsOverlay` routes Find to its search field and
  Report Issue to Support. `SettingsRowIndex` supplies both search and config diagnostic
  destinations. A result mounts the page before it reveals the row and focuses its control.
  Shortcut results focus a binding without running its command. The three list pages host
  their editors inside Settings. `SettingsNavigation` checks for busy work and unsaved drafts
  before a page change can tear down the editor.
- **Settings > Machines lists `TerminalServer.machines`.** With machine tiles enabled it also
  offers This Mac for local appearance edits. A server row shows the machine's name, its
  target in mono and a state word at the trailing edge: Connected in `positive`, Needs Login and
  Needs Update in `warning`, and Connecting or Not Connected in muted ink. The state updates in
  place while the page is open. ↩ or a click opens `MachineFormOverlay`: the name, then a `ConnectionBox` with
  the state word, the target in mono, the one action the state needs and a line that is never
  empty, as `MachineConnection` reads them. It renames, logs in, updates and removes through the
  bundled CLI (`hc machine … --json`, `TerminalServer.change`), off-main, one change at a time.
  In Settings, Log In keeps SSH questions and install consent in the editor.
  Reconnect asks `MachineRedial` for a dial now and hears how it ended:
  `machine.connect` answers with the machine's line, and one still not connected fails with its reason.
  That reason stays through the state event that confirms it, and goes once the machine connects.
  Update takes the action when the machine needs one, or when its `build` differs from the bundled
  server's. A result holds the line for `Motion.Linger.notice`. Remove asks first. `AppDelegate` hands each window the list and the form's actions.
- **A machine login asks ssh's questions in the app.** `MachineSetup` runs Add Machine, Log In or
  Update through the bundled CLI with `--askpass`, and `MachineLogins` gives each run a
  `MachineAskpass` whose token `zen`, as `SSH_ASKPASS`, carries back over the control socket.
  `ssh.askpass` answers only a token one of those runs holds. An add refused with
  `hc_missing` or `incompatible` waits for a yes, then reruns with `--install` on the same token;
  the first login's ssh master is still up, so nothing asks twice. `MachineAction` offers Log In
  while a machine needs a login and Update while its server is incompatible.
- **A Linux machine installs from the app's own payload, with no download.** `hc machine add
  --install` and `hc machine update` pick `Contents/Resources/linux/<arch>/` by the machine's
  `uname -m`, or `Server/linux/<arch>/` beside a dev build's server. The server expands `zen.gz` on
  the Mac and copies `zenterm-server`, `zen` and `ZenTerm_AgentSetup.bundle` to `~/.local/bin`, ghostty's
  shell integration to `${XDG_DATA_HOME:-~/.local/share}/zenterm-server/`, and compiles the
  `xterm-ghostty` terminfo with `tic -x -o ~/.terminfo` when the machine has `tic`. The machine then
  reports `os`, `integration` and `terminfo` in `machine.list`, which `ShellIntegrationLaunch` reads.
  After copying `zen` the install runs `zen setup claude --keep-edits` and `zen setup pi
  --keep-edits` there within a time limit, and reports a failure in `setup_failed` without failing
  the install. An update keeps the machine's terminals running.
- **A machine setup runs in a card the palette opens while a server runs.** `MachineSetupOverlay`
  draws what `MachineSetupDisplay` reads from the `MachineSetup` state: the step's progress, ssh's
  question with its answer, the install confirm, and after an add what the machine still needs.
  Add Machine shows its fields first; Log In to and Update start as the card opens. Return never
  says yes to ssh. Cancel, Esc, a click beside the card, or the card leaving its window during a
  login or an add's connect stops the run: its `MachineDeadline` is cancelled, and `ServerEndpoint`
  ends `hc`'s process group, which `Process` makes `hc` lead, so its ssh ends too. `InFlightAdds`
  holds each target to one add across windows, compared as the server stores it
  (`MachineAdd.storedTarget`). The server finishes an add whose request reached it, so a cancelled
  add's target stays watched, and the machine that lands with it and was not listed when the add
  began is removed. An install or update holds the card, and Cancel there only declines ssh's
  question. The add's target is a `SuggestionField` listing the config's leftover `ssh-host`
  aliases (`FormerRemoteHosts`), then the ssh config's Hosts (`MachineTargets`, read off-main),
  leaving out targets already added.
- **A machine setup can outlive its card.** `MachineSetups` holds setups its caller starts, and lines up
  the ones waiting on a person, for ssh's question or an install's yes. Its `Host` is the window that
  shows them, one `MachineSetupOverlay(answering:)` at a time. `move(to:)` hands the open question to
  another window, or to none, and the run carries on. A host whose window is busy refuses the card, and
  calls `showNext` once it is free. That card names its target, closes when its question is answered,
  and leaves the setup running when it leaves its window. Its Cancel reaches only its own setup: it stops
  a login or an add's connect, and turns down an install offer. While an install runs, Cancel only
  declines ssh's question, and the install carries on. An ended setup stays held until its caller calls
  `release`: `start` retries one that failed or was cancelled, and a finished add keeps what its machine
  still needs.
- **The app owns the adds onboarding starts.** `AppDelegate` holds one `MachineAdds`, so an add outlives
  the Machines step and its window. Its prompts open over the `ShowcaseWindow` while onboarding is up, and
  then in the window a control command would reach. A window with a card, a confirm or a sheet refuses, and
  asks again when a window's card leaves or a window becomes key. A result the step showed is not told
  again. Any other one is a toast, kept until a window is open. The step reads `TerminalServer.machines`
  and never reconnects one. A failed or cancelled add opens its target and name for editing.
  The server gets a lowercase name. After success, the Mac keeps the entered capitalization
  in the machine's appearance, keyed by its server ID.
- **A retired setting gets one toast, at the first launch whose config still holds it.**
  `RetiredSettingNotice` reads the config off-main and shows its toast in the key terminal
  window, else the frontmost one, once the launch windows are open, or in the next window to open
  when none is, then records it in `UserDefaults`. The timed notice waits for onboarding to close.
  It covers `session-persistence = false`
  and any `ssh-host` line. The `ssh-host` toast is sticky and, while a server runs, offers Add
  Machine (`WindowFormsCoordinator.offerAddMachine`), which opens the Add Machine card. It installs
  nothing on its own. The config keeps those lines: an unknown key loads with no diagnostic, and
  `ConfigWriter` keeps it.
- **A default shortcut that moved is offered back.** `MovedShortcuts` is a `RetiredSettingNotice` for the
  default shortcuts of v2.1.0 and earlier that moved since, and it asks at each launch until it is answered.
  A launch with no saved window frame is a new install, so it asks nothing. Review opens a confirm card
  listing each old and new key, and its Keep Old Shortcuts adds
  `keybind` lines, skips any action or chord the config names and any chord the keyboard cannot type, and
  unbinds a default that loses its chord.
- **Writers go through `ConfigFileIO`:** never treat an unreadable file as empty, and
  write through symlinks. `ConfigWriter` preserves comments and unknown keys.

### Theming

**`zenterm-core` reads a theme and derives every color, for both apps.** The Mac finds, reads and watches
the file, and calls `read_theme` with its text and the config's accent once for each theme change. The
answer is an `AppTheme`: the terminal's colors, all set, and the `ChromeTheme`. `ChromeTheme+Mac` turns
its values into `NSColor`, so reading `Theme.current` makes no core call. A tint, one color laid over
another, a chip's edge test and a glass palette's blends each call the core, when a view takes its colors
or draws with one. The font is the config's, and `TerminalTheme.current` joins it to the colors for a terminal.

The core maps ANSI slots onto chrome roles (info ansi[4], warning ansi[3],
destructive ansi[1], accent the theme's slot, working ansi[3], done ansi[4], blocked ansi[1], positive ansi[2], cursor the accent, painted back onto the terminal cursor).
Sixty-seven themes ship; a user file shadows a bundled one. A theme file's `accent-color`
names its slot (unset: ansi[4]; Zen Ink: ansi[2]). With no theme file the app draws Zen Ink, which the core embeds. The same
key in `config` overrides it, and moves the search highlight when the theme sets no search colors. The usage rules are in `docs/design-system.md`.
`onAccent` is whichever of background and foreground has the higher WCAG contrast with `accent`.

- **Ink levels** `faint` 0.41, `muted` 0.53, `subtle` 0.725, `normal` 1.0: the foreground
  at that alpha on a dark theme. `INK_BOOST` lifts fills and tints, never ink.
- **A light theme is translated, a dark one never is.** Every rule here is gated on
  `chrome.isDark`, and a dark theme derives exactly the token values:
  - `frame`, the window shell, is the background shaded `FRAME_SHADE` L\* toward black. A
    dark theme's is its background. `backdropTint` paints it.
  - Each ink alpha is solved against `frame` to the contrast that level holds on Zen Ink,
    as a power of the theme's full ink contrast, raised to WCAG's 3, 4.5 and 7 where the
    theme reaches them, and never below the dark alpha.
  - Each `fill(.rest / .hover / .active)` steps down. Structural fills keep
    their strength.
  - A shadow takes the tier's light shape (`light_blur`, `light_drop`, solved to
    `light_darkening`), and a drawn one reserves `chrome.shadow(_:).room` around its card.
  - `NSApp.appearance` is aqua, so the window blur, menus and pages are light. A dark
    theme leaves it to the Mac. `theme_appearance` in `zenterm-core` decides it, and Linux
    sets GTK's `gtk-interface-color-scheme` from the same answer.
- **Fills are normalized per theme** against a fixed reference separation, never
  scaled down. Text is not normalized.
- **Shadow strength is solved per theme:** each `ShadowTier`'s (`overlay`, `float`,
  `modal`) black alpha hits a target CIELAB darkening of the background, capped at the
  tier's `max_alpha`.

## Durable storage

**`~/.zenterm` holds the work a user would keep if they uninstalled the app.** A checkout with
uncommitted edits belongs there. A preview server, its access token and a window's scroll position
do not. It is per user, on the machine that owns the files, and nothing copies it between machines.

| Data | Where it lives |
| --- | --- |
| Work the user keeps | A feature's own namespace in `~/.zenterm`, or a location the user chose. Git owns checkout contents and registration. |
| Settings and launch recipes | The config files. |
| Live layouts, recovery journals, private decision records | The app's state, in the XDG folders on Linux (`xdg` in `zenterm-core`). |
| Sockets, caches, search indexes | Runtime and cache folders. Losing an index loses no work. |
| Credentials and live capabilities | Never in the store. |

ZenTerm writes two namespaces. `WorktreeStore` owns `worktrees`, and `WorkspaceStore` owns `workspaces`, which holds
[kept pages](#kept-pages).

- **`zenterm_home` in `zenterm-core` derives the path** from the owning machine's absolute home. It
  reads no disk and no environment, so it answers for another machine's home too. A home that is
  unknown or not absolute has no ZenTerm home: the caller reports that and writes nowhere else.
- **`write_managed_file` in `zenterm-core` writes a file ZenTerm owns** at
  `~/.zenterm/<namespace>/<folders>/<name>`, on this machine only. It blocks on disk, so it never
  runs on the UI thread. Git's files and the files of a page never go through it.
  - Every component is one name. Traversal, a link below `~/.zenterm`, and a file or folder of the
    wrong kind are refused. `~/.zenterm` itself may be a link, so a user can keep the store on
    another volume.
  - It holds each folder open once checked and works relative to it, cleanup included. Swapping a
    folder for a link during a write cannot send the file elsewhere. A folder moved during a write
    takes the file with it, and the returned path is then the old one.
  - It creates missing folders as 0700 and files as 0600, and never creates the home. A new one
    also takes any access control list its folder passes on. An existing folder's permissions stay
    as they are.
  - A replaced file keeps the owner, group, mode and access control list it had when the write
    began. On Linux that is every `system.` and `security.` attribute the file lists. They go on
    the temporary file before the contents and are read back after. If one cannot be read, set or
    kept, the write is refused and the previous file stays. So is a write over a file whose list
    denies deletion. Other extended attributes, such as Finder tags, are not kept.
  - It syncs the parent of every folder on the path, also of one that exists, because another writer
    may have created it and not synced it yet. It then writes and syncs a temporary sibling, renames
    it over the file, and syncs the folder. A failure before the rename removes the temporary file
    and leaves the previous one. A crash can leave the temporary file.
    `NotConfirmed` says the new contents are in place but may not survive a power loss.
  - The guarantee covers one file. The last of two writers wins, so a feature with concurrent
    editing handles its own conflicts.

A feature that keeps work there:

- Names its namespace, owning machine, writer, retention and the action that deletes its files.
  Nothing cleans the whole store. Closing a session, expiring history or removing a recipe deletes
  no kept work, and removing a checkout touches no other namespace.
- Looks up paths without creating anything, and creates folders when it first writes.
- Prefers files a person can open. It versions its own structured formats, validates before it
  replaces, leaves a newer format alone and keeps the original through an upgrade.
- Treats what it reads as untrusted, also after a restore from backup. A file's presence runs
  nothing, grants no permission and proves no answer. The store is not a sandbox against other
  programs running as the user.

### Kept pages

`zen page new <template> <name>` keeps a page in `~/.zenterm/workspaces/<workspace>/pages/<name>`, and `zen page list`
reads them. `WorkspaceStore` in `WorktreeKit` picks the folder. It runs in `zen`, on the machine `zen` runs on.

- **The main checkout's folder names the workspace**, through `WorktreeStore.slug`, so every worktree of a repo shares
  one folder. Outside git it is the deepest configured workspace that holds the current folder, else the current
  folder.
- **`workspace.json` records which folder it belongs to**, as `{"version": 1, "folder": "<path>"}`. When another
  workspace has the plain name, the next one takes the name with the suffix its worktrees' folder has, and keeps it. A
  folder with no record belongs to the first workspace that keeps a page there. So does one whose recorded folder is
  gone, unless it may be out of reach, such as on an unmounted disk. A record from a newer version, or one `zen` can't
  read, is refused and left alone.
- **A checkout git can't read is refused**, such as a worktree whose repo a sandbox hides. Its own folder would name the
  wrong workspace.
- **A claim holds a lock on `workspaces/.lock`**, because the last of two writers to a record wins.
- New folders are 0700 and a new page's files are 0600. A link at `workspaces` or below is refused, and `zen page list`
  leaves one out.
- **ZenTerm deletes no kept page.** Removing a worktree, a workspace or the repo leaves them. A person deletes the
  page's folder.
- A repo whose folder is renamed starts a new folder, and its pages stay in the old one. So does one that moves while it
  has the suffix, which comes from its path.

## Worktrees

`WorktreeStore` lists, creates and removes a repo's worktrees on a given machine, through
`MachineCommand`; its worktrees live in `~/.zenterm/worktrees` under that machine's home
([Durable storage](#durable-storage)). Headless
and blocking; callers hop off-main. The ⌘P picker folds the closed ones under each workspace and lists them by branch, or short head when detached, creates with ⌥⏎ and removes with
⌘⇧⌫, or from the row's actions menu. A workspace's sidebar row creates them too, with its hover ＋ or ⌥⏎, and reads the
workspace's entry fresh for the card. A worktree's own sidebar row removes it. Both removals ask through
`WorktreeRemovalRequest`. Settings does not list them.

- **Git is the whole registry** (`worktree list --porcelain -z`): record one is the main
  checkout, `prunable` records drop, and only a create rollback prunes.
- **Rows group on `git rev-parse --git-common-dir`**, canonicalized, not `GitRepo.repoRoot`.
  The first workspace in config order with worktrees claims a common dir.
- **Location:** `~/.zenterm/worktrees/<repo-slug>-<digest>/<branch-slug>`, keyed on the
  main checkout. Branch slugs are lossy, so `destinationExists` names the holding branch.
- **A workspace inside a repo belongs to the repo.** The worktree is cut and keyed at the root
  and holds the whole tree, so the tab and `carry` land at `GitRepo.mirrored`: the workspace's
  own folder in the new checkout. When the base branch has no such folder, `mirrored` is nil:
  the tab opens at the worktree root and `carry` skips every entry as
  `workspaceNotInTheWorktree` rather than copying to the root.

### Creating

`create` takes a `Base`: `.defaultBranch` (`origin/HEAD`, `origin/main`, then local
`HEAD`), `.currentCheckout`, or `.ref`, verified as a commit and peeled to its id, else
`baseNotThere`. `unbornHead` for a repo with no commits.

- **Branch names are validated before any mutating command**, and a leading dash is
  rejected by hand (`check-ref-format` accepts `-m`).
- **Branch and folder are claimed, not checked:** `git branch --no-track -- <name> <base>`
  (or `push.default=simple` refuses the first push), then
  `createDirectory(withIntermediateDirectories: false)`, then `worktree add` without `-b`.
  The rollback deletes only what was claimed, and leaves a branch that moved.
- **Rollback order:** `worktree remove --force`, directory, `prune`, then `branch -D`.
  Unfinished steps are named in `rollbackIncomplete`.
- **Existing branch** (`create(existingBranch:in:)`): no branch claim, and the rollback never
  touches the branch. It refuses a branch held by a linked worktree or a dirty main checkout
  (unreadable counts as dirty, via `holders(in:)`), and one with no local default to move to.
  A clean main checkout moves to the local default after the folder claim, and back on failure.

The create card replaces the picker and reopens it on cancel. Its branch field is a `SuggestionField`, a `FieldBox`
plus `ListPopover`. `CreateTarget` carries the repo to
branch in and the workspace to carry from. `WorktreeStore.make` is the one create pipeline
(create, carry), shared by the chrome and `zen`. `WorktreeCreation` runs it off-main for the
card, passes its phase line and mirrors the entry. `zen worktree` runs it in its own process,
and asks the app to open the result only with `--open`.

### Carry

The workspace `carry` key names ignored files to copy into a new worktree.
`WorktreeCarry.copy` reports what did not arrive and never throws.

- **Picked, never typed:** the workspace form lists `git status --porcelain --ignored`
  merged with existing `carry` entries. A folder spraying ignored files folds to one row;
  folded files stay searchable. Users read "copy", the key stays `carry`.
- **Allowlist, not denylist.**
- **`sh` on the worktree's machine, through `MachineCommand`** (`CarryScript`), on this Mac
  too, so no carry or removal path touches the file system directly. One run reads every
  path's kind and its `realpath` before anything copies, and `WorktreeCarry` decides from
  those. Each carried entry is then one `cp -pR` run (`-c` on a Mac, which clones and falls
  back to a byte copy), so the card names the entry it copies. `cp -R` keeps symlinks as
  symlinks.
- **Refusals:** tracked files (a tracked folder copies only its ignored contents), unreadable
  repos, entries that resolve outside the workspace or land through a link outside the
  worktree (checked on `realpath`), and destinations that exist, also when an earlier entry
  of the same carry wrote them, or that appear between the check and the copy. Parents are
  created first; a failed copy removes everything that run wrote, and its reason is `cp`'s
  cause. A copy run that times out or loses its server is undone with `rm -rf` on its
  destinations.
- **The removal confirm lists what is still carried** with `WorktreeCarry.carried`, the same
  facts run. When that run fails it lists every entry, so the confirm may overstate what it
  deletes and never hides it.

### Removing

- **`remove` is `git worktree remove --force`**, not cancellable. Locked worktrees are
  refused; the branch is untouched.
- **`state`** returns every uncommitted and untracked file (`--porcelain=v2
  --untracked-files=all -z`), or nil when git cannot be read. Lost commits are
  `rev-list --count HEAD --not --glob=refs/*` plus other worktrees' HEADs, run on every
  removal.
- **The confirm is `ConfirmCard` over the picker**, shown by `PaletteOverlay.presentConfirm`.
  `WorktreeRemovalMessage` builds its items (pure, tested); `ConfirmCardChecklist` and
  `ConfirmCardList` draw them; lists cap at 8 rows via `WorktreeRemovalRollup`. The read
  runs off-main and presents only if the same picker is still up.
- **`WorktreeRemovalTracker` is app-wide and runs the delete**, because closing tabs can
  close the window first. A removing row reads `Removing <name>…`. Tabs close on
  `Change.removed`, never on confirm or `failed`, matched by `TabController.openedCWD` or
  by the workspace's `WorktreeOrigin`, and closing them leaves the card up. The finish re-lists.
- **An open worktree row removes like a Configured one.** It reads `Removing <name>…` while
  the tracker holds it, and the finish rebuilds Open from `runningWorkspaces()` and drops
  Open elsewhere rows inside the path, with a closed parent's ghost once it has none.
- **A worktree removed outside ZenTerm stays open, marked `removed`.** The title poll checks
  `<worktree>/.git` off-main, skipping a path the tracker is removing and an unmounted volume. It
  checks only this Mac's worktrees: another machine's folder exists only there, so its own app marks it.
  The sidebar and picker read `WorkspaceController.isWorktreeRemoved`, and an open picker in
  any window refreshes when it flips. A toast says so once and offers Close Workspace, ⌘⇧⌫
  on its picker row does the same, and the mark clears if `.git` comes back. It never auto-closes, because
  an agent in its panes may still be running. A session that would inherit a folder inside it
  (a split, drawer or float, a new tab in a configured workspace, a tab or window under
  `tab-inherit-cwd`, and a tab `zen` opens in its caller's folder) starts at the parent
  workspace's folder instead (`WorktreeOrigin.relocating`). A `cwd` passed to `zen tab new` or `zen pane run` is used as
  given, and `zen` starts a terminal whose inherited folder is gone where its worktree came from.

### Subprocess, MachineCommand and GitCommand

`MachineCommand` runs one program in a folder on a `Machine`, and every git and worktree call
goes through it. For this Mac it runs `Subprocess`; for another machine it sends the server's
`machine.exec` with `on` and blocks its caller's thread on the answer. The server's answer is the
deadline: it ends the program at its timeout and the call at `machine_timeout` past it, and a lost
connection fails the call, so a rollback never runs beside a program still running. The client's
own guard is 300 s past the program's timeout, for a server that never answers. Two transports, because an exec through the server costs far more than git itself,
and the server refuses a 17th concurrent exec. `MachineCommand.fileExists` is a `stat` on this Mac
and `test -e` elsewhere, and answers nil when the check could not run, which no caller reads as
missing. A remote machine's home comes from a command run there with no folder, cached until the
server changes.

### Pasting into a pane on another machine

A program on another machine reads that machine's clipboard, never this Mac's, and a path on
this Mac means nothing there. So nothing writes another machine's clipboard: copied files and a
copied image go there as files beside the pane, and their paths there are pasted.

Cmd+V reaches `ClipboardPaste` from the Edit menu, which pastes what `TerminalPaste` reads off
the clipboard. Copied files paste as their shell-escaped full paths, joined by spaces, image or
not. A path with a control character is never typed, since a line break acts as Return even
escaped, so its paste types nothing and says so. A pane on another machine gets each file sent
there first through `terminal.put`, at most 8 MB, and the paths there are pasted once the sends
end. A folder, a larger file or a failed send is named in one toast. With no file and no text, an
image presses Ctrl+V into a pane on this Mac, and goes as a file into a pane on another machine.
Anything else pastes its text. A program never reads the clipboard. No ZenTerm key reaches
ghostty's own paste, so every read `GhosttyApp.readClipboard` sees is a program's, and it reads
nothing off the pasteboard. It answers each one with no contents and no types, never as
unavailable, since libghostty then sends an OSC 52 read no reply. `confirmReadClipboard` denies the
read, which answers an OSC 52 read with empty text and a Kitty read with `EPERM`. That needs
`clipboard-read = ask`, since `deny` also sends an OSC 52 read no reply. A Kitty read that only
lists types skips the confirm and gets an empty list. A program's clipboard write still sets the clipboard.

Ctrl+V reaches `ClipboardPaste` through `KeyInterceptor`'s `onKeyToFocus`, which can take a key
so the pane never sees it. On a pane on another machine it takes Ctrl+V when the clipboard holds
files, which go as for Cmd+V, or an image alone. Text, or nothing, leaves Ctrl+V to the program,
as does any key into a pane on this Mac. It decides on the offered types alone, on main, and
reads the file URLs off main. `ClipboardImage` reads the image off main, since a
promised image renders in the app that copied it, in the order PNG, JPEG, WebP, GIF, then
BMP or TIFF. The first four go with their own bytes. BMP and TIFF go as PNG, and TIFF comes last
since macOS offers one beside every image it decodes, HEIC among them. Sends to one pane run one
at a time, so each paste's paths land in the order of the presses. On any failure nothing is
typed and a toast says why.

Files dropped on a pane paste as copied files do, here or on another machine. `HostWindow` is the
one drag destination, and `FileDrop` finds the terminal by a hit test, so a float or a modal over a
pane keeps the drop from it. The drop focuses its pane. A page and a text field take their own drops.

`Subprocess.run` is the app's one run-and-capture `Process()` site, blocking by design. Both
pipes drain concurrently before it waits for exit, or a full stderr buffer deadlocks. Each drain
gets its own thread, never the global dispatch pool, which AppKit can saturate. `GitCommand`
runs git through `MachineCommand` and, on this Mac, gates on `xcode-select -p`, since `/usr/bin/git` without Command Line
Tools opens a system prompt. Only a yes is cached, so installing the tools needs no restart.
Every git call is bounded: a read (`GitCommand.Bound.read`) gets 30 seconds, and a change that
checks out files (`.change`, worktree create and remove) gets 5 minutes. Past the bound,
`Subprocess` terminates the child's process group, then kills it, so hooks git started stop with
it, and the call fails with `GitCommand.TimedOut`, which callers can tell apart from a non-zero
exit (`GitCommand.Failure`). A create that timed out rolls back under the read bound, since the
hook that hung it would hang the undo too. A hung repo therefore holds a churn or worktree probe
slot for one bound at most, and a hung create fails into the overlay's error line, which is what
unlocks its Esc.

## Keep Awake

`KeepAwake` is the person's hold on idle sleep, owned by `AppDelegate` and handed to every
`WindowController`, so a command in any window changes the same hold. Its power assertion covers
that hold alone. A pane's hold (`zen awake on`) belongs to the server of the machine the pane runs
on, which asserts for it, ends it with its pane or at that machine's battery stop, and keeps it
after the app quits. `TerminalServer.awakeHolds` mirrors every machine's holds from the terminal
events, and `KeepAwake.paneHolds` counts them per machine. This Mac's holds turn Keep Awake on;
another machine's only list under that machine's name in the popover, with an End button that
sends `awake.off` with `on`. Turn Off ends the person's hold and this Mac's pane holds, never
another machine's. The person's hold ending on its own leaves the pane holds, and its toast says
panes still hold the Mac. It posts
`.keepAwakeDidChange` on each change, including a change in the agent count. Each window's
`KeepAwakeMenu` renders the hold from it: the sidebar footer's indicator, its popover, and the
collapsed sidebar toggle's dot. It ticks only while a timed or grace hold shows a countdown, once a
minute or once a second as the text needs. On wake it re-checks its
deadlines against the wall clock, since a run-loop timer pauses while the Mac sleeps. The IOKit power assertion, the battery reading and the timers sit behind
`PowerAssertions`, `BatterySource` and `MainClock`, so the state machine is tested against
fakes. The battery is read on IOKit's change notification, never polled.

"Until Agents Finish" counts the working agents in every window (`AttentionStore.working`). A
process with no agent, such as a dev server, never counts, or the hold would never end. Each
window reports a change through `onWorkingAgentsChanged`, and `KeepAwake` recounts on it. A release you did not trigger raises a toast in the key terminal window, else
the frontmost one; turning it off yourself raises none.

## Updates

`UpdateController` owns Sparkle's updater and one `AppUpdate`, the app-wide update status
(available, downloading, preparing, ready, failed, retrying, up to date, couldn't check) and its release,
which is missing when Sparkle never named one. `ZenUpdateDriver` maps Sparkle's callbacks onto it, and it
posts `.appUpdateDidChange` on each change. Preparing is Sparkle's extraction and starts its own fraction.

`ReleaseFeed` reads the appcast description as plain bullets unless the highlight metadata matches
all bullets before truncation. It builds the website link from the offered `X.Y.Z` version, never from
the installed version or the feed's link. A build number alone has no release page.

The offer and the ready update each carry a reply of their own, and Sparkle takes each once. `AppUpdate`
spends a reply before it sends it and moves the status first, so a second window's click finds nothing to
answer. Later answers nothing: it closes the dialog, and the offer, the work and the reply stand. Only
Skip and a finished session clear an offer. A standing offer keeps Sparkle's session open, so scheduled
checks wait. Once Relaunch has spent its reply, Sparkle sends the quit through
`showInstallingUpdate`, and `AppUpdate` holds its retry, which Relaunch may call each time a quit is refused.

A failure after the person chose Update keeps the release as failed when Sparkle dismisses the session, and
is a toast only when no window shows the dialog. Try Again shows as retrying at once, but its check waits
for Sparkle's `sessionInProgress` to turn false, because Sparkle ignores a check until then. The
same version resumes on its fresh reply, a different one is offered for review, and one ready to install
waits for Relaunch. No update clears the offer, and a failed check leaves Try Again.

`UpdateFlow` is what the update surfaces read and answer through. Each window has an `UpdatePresenter`, which
shows one of two things while there is an offer (available through retrying): the entry point or the
`UpdateDialog`. The entry point (`UpdateEntryPoint`) is an `UpdateCardView` above the sidebar footer, or an
update button beside the sidebar toggle while the sidebar is collapsed. It only opens the dialog, and it does not
change with the work. Every way a window closes its modal ends in the dialog's `animateOut`, which restores that
window's entry point before the focus returns.

The dialog draws `UpdateDialogContent`, split into the release and the footer. A progress tick changes only the
footer, so the notes keep their views and scroll position. A different release rebuilds the notes. The footer
holds the actions or the progress at one height. When a focused action disappears, focus moves to Close. Up to
date and couldn't check are toasts in the key terminal window, else the frontmost one. The dialog dims the whole
window through `ModalShell.dimsWindow`.

## zen-server

`ServerKit` is the client for zen-server. It sits below the seam: the chrome sees
terminals, never the protocol. The chrome imports it only for the launch types
`PaneLaunchScript`, `ShellIntegrationLaunch` and `MachineFacts`, which need no app state,
and for a server's names: `SocketFlavor`, `ServerIdentity`, `ServerLabel` and
`TerminalAddress`. The `serverkit_names_in_chrome` lint rule rejects any other public
ServerKit type in the chrome: `bin/lint` reads ServerKit's types from its source each run.
The app still decides which programs mark their exit and the shell of a machine that
reports none.

- **One `hc connect` child is the connection.** `ServerConnection` says `hello` in plain
  mode with `framed: true` and the protocol generation, then speaks frames
  (`u32le channel | u8 kind | u32le length | payload`). Channel 0 carries JSON-RPC both
  ways. `terminal.attach` answers with a channel for that terminal's stream. `hc connect`
  starts the session's server when none is running.
- **Each machine runs its own server, and the app talks only to this Mac's.** This Mac's server
  dials each machine added to it over ssh, mirrors that machine's terminals and relays their
  events, each address prefixed with the machine's name: `air/t7`. A call that names a terminal
  goes by its address. One that names none takes `on: <machine>`: `terminal.run`, `machine.exec`,
  `file.*`, `doc.get` and `doc.set`. A relayed attach rides the app's own connection. A server
  answers the server that dialed it as it answers a local client. Calls the other way reach only
  `terminal.send`, `get`, `read` and `wait`, on a terminal that started work on the calling
  machine, so a helper there reaches its parent here. A server asked over a machine line lists and
  streams only its own terminals, so two Macs that added each other never echo, and a Mac shows
  another's workspaces only once it has added that Mac. The server redials a lost line with
  backoff up to 30 s. `MachineRedial` asks it to dial each unreachable machine at once
  (`machine.connect`) when the Mac wakes and when the network path comes back up.
- **A server of another generation fails `connect()`** with
  `ServerError.unsupportedGeneration`, whether the server refuses the hello or answers
  with another generation. One that comes back on another generation after a drop ends
  every attachment, and every later call throws that error. `connect()` gives up after
  `ServerLink.helloTimeout` without a hello.
- **Every call has a deadline.** `ServerCallDeadline` sets one per method, past zen-server's
  own for the same call: an exec gets its timeout plus the server's dial, forward and
  teardown time, and `machine.connect` gets the server's dial wait. A call with no reply by then throws `timedOut`, and a reply that comes later is
  dropped.
- **No I/O on the caller's thread.** Each link has a reader thread and a serial write
  queue. Each attachment delivers its events in order on a queue of its own, and credits
  an output chunk once its handler returns.
- **A dropped link reconnects and reattaches.** Pending calls throw `disconnected`, the
  connection reconnects with backoff, and every attachment reattaches at its last size and
  display. A `detached` event marks the stream going down and a `reattached` event precedes the
  server's repaint. A reattach refused with `unavailable` retries until the terminal comes back
  or the attachment detaches; any other refusal ends the attachment with the terminal's ending. Keystrokes written while a stream is down are held,
  up to the last 1 MiB, and sent in order once it reattaches. Bytes already handed to a link
  that died before the client noticed are lost.
- **Only a closed connection stays down.** A server stopped under an open connection is
  started again by its reconnect, through launchd, so it outlives the process that stopped it.
  `ServerEndpoint.stop()` runs `hc server stop`, and `TerminalServer.close()` ends the
  connection for good: close every connection to a session before stopping it.
- **Removing a worktree ends its builds' sessions on this Mac.** `WorktreeStore.remove` first stops the
  `build-<hash>` session of each `.build/*/{debug,release}/ZenTerm` and
  `.build/out/Products/{Debug,Release}/ZenTerm` in it, through the
  worktree's own `Server/zenterm-server`, and removes that session's state folder. A build still
  running keeps its session, since it would start a stopped one again. The last running
  instance of that build ends the session itself when it quits after its worktree is gone.
  Each instance holds a shared `flock` on its flavor's `FlavorInstances` file, which tells quit
  whether it is the last. `ServerConnection.stopServer` sends `server.stop` over the open
  connection, since the worktree's `hc` is gone too, and the build then removes the state
  folder. Its quit confirm counts server panes as work, since the quit ends them. The
  installed app and a build whose worktree exists leave their session running on quit. A
  build's session on a machine it added keeps running: nothing stops a session on another
  machine.
- **Every launch ends the sessions of builds whose worktree another tool removed.** A build
  with a session writes its binary's path to `zenterm-build` in that session's state folder.
  At launch, off main, any instance stops each `build-*` session whose recorded binary and
  worktree are both gone, through its own `zenterm-server`, and removes the state folder. A
  worktree on an absent `/Volumes` disk is not gone, and a session whose `FlavorInstances`
  lock a running build holds is skipped, since `proc_pidpath` loses a deleted binary. A session with no record, or a record whose path does not hash to
  the session's name, is left alone.
- **A terminal is kept unless its program's end closes its pane.** `TerminalServer.request`
  runs each terminal with `keep`, except one whose config clears `restartsWhenLost`, which
  `ShellLaunch.program` does for a `zen pane run` job that closes on exit, so a signal that
  ends the job ends its pane. The server recovers a kept terminal it loses to a reboot, its holder, a server stop or a signal, in place and
  at the same address: with the resume command the program reported over OSC 7577, else the
  run request's `restart_shell` in the terminal's last folder. That is `ShellMachine.shellArgv`,
  the `shell` and `shell-args` of the pane's machine's own config when the pane opened, which another
  machine's server reports as `configured_shell`, and a shell pane gets its own
  integrated launch because only its saved environment carries that shell's integration. No other program reruns. The server
  recovers at its own start, with the environment the run request carried, so a shell
  recovered after the app bundle moved keeps integration paths into the old bundle. A program
  that exits with a code, or is killed, ends for good. A run the server gives up waiting on can
  still start, so a pane that fell back to running directly ends any terminal carrying its labels.
- **A kept terminal's attachment outlives a loss.** When the server closes a stream and the
  terminal's record is still live, the attachment waits instead of ending, and reattaches to
  the restarted program. Input written for the lost program is dropped, never replayed into
  its replacement. An attach the server refuses as `unavailable`, which is how a kept terminal
  answers until its new program runs, is waited out like a lost link.
- **zen-server injects no shell integration.** `ShellIntegrationLaunch` (ServerKit) builds
  the argv and environment libghostty gives a shell it starts: terminfo, `GHOSTTY_*`, and per
  shell `ZDOTDIR`, bash's `--posix` and `ENV`, or `XDG_DATA_DIRS`. It takes the machine's
  `MachineFacts`: its home, its OS, the integration folder, `terminfo` and `bin`, the folder of
  its app's binaries, that its server reports in `hello`. A machine that reports no OS is a Mac.
  A Mac's `/bin/bash` is bash 3.2, which the bash integration cannot run, so it runs plain there.
  A Mac's launch sets `TERMINFO` to the app's `terminfo` beside its integration folder. On Linux,
  the launch sets `TERMINFO` when the server reports a `terminfo` folder, even without shell integration. This Mac
  uses the app's own bundled folder when its server reports none, as a dev build's or a test's
  server outside ZenTerm.app does. A machine with no folder runs its shells plain, with no prompt
  marks. On this Mac it extends the app's own `ZDOTDIR`, `ENV`, `HISTFILE`, `XDG_DATA_DIRS` and
  `MANPATH`, which this Mac's server inherited, and checks the folders exist. For another machine
  it extends the defaults and sets `GHOSTTY_BIN_DIR` to its `bin`. On Linux, Bash launch checks
  for its startup script on the machine and preserves its `ENV` and `HISTFILE`. The server appends
  its `bin` to a terminal's `PATH` itself. `ShellIntegrationParityTests` holds it to what a real
  surface's shell receives.
- **`TerminalServer` (TerminalKit) is the app's one connection.** `AppDelegate` makes it at
  every launch. Nothing registers a login item: the first `hc` call of a launch starts the
  session's server when none runs.
- **A launch restarts a server that is not the bundled one.** `ServerConnection.connect`
  first runs `hc server status` and compares the running core with `ServerEndpoint.executable`:
  its version against `hc --version`, and the file it runs against the bundled file, by device
  and inode. `RunningExecutable` reads the core's file from its lowest file-backed memory
  region (`proc_pidinfo`), because `proc_pidpath` names whatever file is at the path now. Two
  app releases can bundle one server version, so the file is what tells an updated app's server from the one still running the replaced binary, at
  another path or the same one. A file rewritten in place keeps its inode and reads as
  unchanged. On a difference it runs
  `hc server restart`, which starts a core from the bundled executable while each holder
  keeps its programs running. A hello refused with `unsupported_generation` restarts the same
  way and connects again, but only before the connection's first link: later, another app's
  launch moved the server, and restarting back would end that app's panes. One connection
  restarts at most once, so a core whose file cannot
  be read costs one restart per launch. Two app copies at different paths that share a session restart its core
  on each one's launch. A reconnect never restarts.
- **A pane runs on its workspace's machine.** `TerminalSurfaceConfig.machine` names it, so a
  split, tab, drawer, pane float, tool float or Scratch in another machine's workspace runs
  there. Another machine's pane has no direct fallback, so its surface starts first, waits for
  its laid-out size, and the run carries that size: the first prompt draws at the pane's grid,
  never the server's 200x120 default. A run that fails leaves the pane open with the error.
  Before a tool float opens on another machine, `ToolFloatLaunch` asks that machine's
  shell for `command -v` through `MachineCommand`. csh and tcsh run `-f -c` and source
  the login files in a login's order, then `which`, since they refuse `-l` with `-c` and tcsh has
  no `command`. A missing tool opens no
  pane, though a command that sets its own environment or that the shell must read is left to its run, and a machine the check cannot
  reach skips the Git probe. There a float runs in the workspace's folder, since its `dir` is
  this Mac's path. A tool float ends with the app: quit and a last-window close end it before
  the detach, and quit waits up to 1.5 seconds for those ends and any run still starting. A machine whose server reports no shell runs `$SHELL -l -i`, or `-l` alone for csh and tcsh, else `/bin/sh`, and a new
  workspace there with no reported home starts in the folder a `pwd` with no folder prints
  there, else `/`.
- **A file link in a pane on another machine opens a copy from that machine.** libghostty
  resolves a path against this Mac's files, so `ClickedLink` opens only a link with a scheme
  other than `file`, `http` and `https` itself, and hands a path or `file://` link in a pane with a machine to the
  chrome as a `RemoteFileLink`, left as clicked: a relative one joins the pane's `foreground`
  folder. `RemoteFileOpener` fetches a regular file with one `sh` script through `machine.exec`,
  capped at the 8 MB of output `machine.exec` keeps, writes a read-only, quarantined copy under
  `ZenTerm/Remote Files/<machine>/` in this Mac's temp folder, and opens it. Anything else, or an
  unreachable machine, opens nothing and shows a toast.
- **A web link in a pane on another machine opens a page in this app.** Once `ProgramLinkPolicy`
  lets it open, `ClickedLink` hands it to the chrome as a `RemoteWebLink`. `OpenPages` opens it in a new tab of the
  clicked pane's workspace with no parent, so it is the person's page, and a loopback address rides
  that workspace's forward. A float's program can run on a machine its workspace is not on. A
  loopback link there opens in a workspace on the program's machine instead.
- **`zen` talks to its machine's server, and to the app for the screen.** A verb both can answer
  goes to the app while one answers, so `zen` behaves as it does with a window open, else to the
  server, and the two answers differ as `docs/control-protocol.md` says. A pane that found the
  app by search, not through its own socket, keeps its own server when several apps answer or the
  one found runs another session. `VerbRoute` is the one
  place `zen` picks that side. `MachineServer`
  finds the pane's own session, else the session of the build `zen` ships in, and connects with
  `restartsServer: false`, so a `zen` call never restarts a server and ends an app's panes.
- **Local panes start through it, local tool floats never do.**
  `WindowWorkspacesCoordinator.surfaceStart` hands shells, workspace programs, drawers, pane floats,
  Scratch and another machine's tool floats to `TerminalServer.start` with `ServerLabel`s:
  `zen.workspace` and `zen.tab` hold the workspace's and tab's document keys, and `zen.pane` the
  pane's `$ZEN_PANE` token. `TerminalServer.runRequest` adds `zen.started-by`, the core id of the
  app's own server, because two Macs' apps mint the same tokens on one server. Scratch and a tool float carry `zen.tool` with the float's id
  (`scratch` for Scratch). Scratch carries its pane's token too, and a tool float carries none.
  It runs the terminal first, then starts the surface on the external backend and attaches,
  so a server that cannot run it leaves the pane to start directly, and the surface reports
  `TerminalLinkState.direct`. A plain shell whose folder is gone starts in its machine's home
  instead, still on the server. A pane with a chosen command and a `requiresServer` launch never
  do. The server's error for a missing folder is the one for a missing program, so
  `TerminalServer.run` tells them apart by running the shell again at home. The server reflows the
  screen to the attach size and paints it with hard line breaks, so an attach at any other
  size splits every wider line for good. The attach waits for the surface's first laid-out
  size, at most 100 ms. Then it takes the surface's grid once its view has laid out, since a view
  laid out at the birth size gets no resize, else the terminal's recorded size, never the
  surface's provisional one. A pane resized while its attach is in flight drops that paint and attaches
  again at the new size. A program that ends before its pane attaches shows the text it left,
  and its pane answers with the program's exit code. The run request is built once the
  connection says hello, and sends only `ShellIntegrationLaunch`'s variables with the pane's
  own over them: the machine's server supplies its base environment. On this Mac it also sends
  the app's `PATH` with the app's own binaries' folder appended, since this Mac's server
  inherited the app's environment, so `zen` is on `PATH` in a shell with no integration too.
  An app launched from another ZenTerm's pane, which `HC_TERMINAL_ID` marks, first removes the
  folder its inherited `GHOSTTY_BIN_DIR` names from every colon-separated variable, `PATH` and
  mise's `__MISE_ORIG_PATH` among them, and points `GHOSTTY_BIN_DIR` at its own, before the
  server or libghostty copies the environment, so its shells find its own `zen`.
  A run on another machine sends none of the pane's `ZEN_CONTROL_SOCK`, `ZEN_SOCK` and
  `ZEN_PANE`, which name this Mac's app. `PaneEnvironment.leavingThisMac` drops them after the
  run's `zen.pane` label is read from them.
- **A pane never ends on a lost link.** An attach that fails while the link is down retries,
  reconnecting each pass, for as long as the pane is open; a restored pane whose server is
  unreachable waits the same way and never falls back. `ServerTerminalLink` reports
  `reconnecting` through `surface(_:linkStateDidChange:)` when its attach fails that way or its
  attachment detaches, `waiting` once it has stayed down past `TerminalServer.inputCutoff`, and
  `connected` once it binds again, and `GhosttySurface.linkState` holds the latest. While waiting it
  drops new keystrokes; what it held before is still sent. Pane, drawer and float pane headers show
  every state but `connected`.
- **An offline machine's panes wait for it.** The app says `quiet_loss` in `hello`, so the server keeps a
  relayed stream open through a lost line with no text in it, and resumes it with a repaint. The
  machine's state says the line is down: `TerminalServer` moves each of its panes to
  `unreachable` while it is unreachable, needs login or needs update. A pane leaves it once its
  machine is connected and its repaint has arrived, since the server lists the machine connected
  before it reattaches each viewer. Output and machine events reach the pane on different queues, so
  each carries the `streamPosition` it was read at, and a repaint is output after the offline event. Connecting changes nothing. An unreachable pane sends keystrokes, never holding them itself, only
  over an open stream to a server whose `hello` names `held_input`: that server holds them under its own cap.
  It drops them otherwise. A stream that closes while its
  machine is down finds `terminal.get` answering `unavailable`, and waits as a detached attachment.
- **Close ends a terminal; quit and closing the last window detach it.** A terminated surface
  tells its `ServerTerminalLink` through `ExternalTerminalIO.surfaceTerminated`, which kills the
  terminal, retrying across a dropped link for longer than the reconnect backoff. Quit calls
  `TerminalServer.detachAll` before the window teardown, so the same
  teardown detaches instead, and quit asks only while a surface the server does not serve
  is open. Closing the last window does the same for that window once the layout is being
  recorded: `AppDelegate` writes the layout with the window still in it, stops recording, and
  calls `TerminalServer.detach` on the window's surfaces before its teardown. A detached link
  never ends its terminal, even from an attach still in flight. A surface closed before the
  detach still ends the terminal its run starts after it. That close asks while a
  surface the server does not serve is open, and once ever (`LastWindowNotice`) when a served
  program is busy, to say ZenTerm stays in the menu bar. Closing any other window ends its
  terminals. A server shell is not the app's child, so `ShellSessionLedger` never records it.
- **Quit and End Programs kills every terminal, then quits.** It confirms in a window, opening
  the last layout first when none is open. Quit then detaches as usual and ends each live terminal
  of the session through `TerminalServer.endEveryTerminal(by: .user, within:)`, another instance's
  included, as the user's close.
  It kills rather than stopping the server, because a kept terminal the server stops restarts at
  its next start. The next launch closes the killed panes, except a workspace tab's main pane,
  which reruns its command.
- **The app outlives its last window.** `MenuBarPresence` shows a status item while no window
  is open, and while one is unless `menu-bar-with-windows` is off. The last window closing sets
  the activation policy to `.accessory`, so the Dock icon goes; a window opening sets `.regular`.
  The item goes when the app quits. The control and nav sockets keep answering, so `zen` and
  agent hooks reach the app. The status item, a relaunch
  from Finder, a notification and the `new_window` action reopen the last layout through the
  launch's restore path, after the last window's layout write lands, and record again once it
  finishes. Without a server, or in a second instance of the flavor, they open one fresh window.
- **The status item's menu reads the server, never a window's agent store.** Every per-window
  agent store goes with the last window, so `MenuBarContents` joins the server's live terminals
  on every machine, by their `zen.workspace`, `zen.tab` and `zen.pane` labels, with the open windows' workspaces,
  or the workspaces the last window held as it closed, which name them, and reads each agent's
  state from `ServerAgents`. Its workspace rows and Quit's subtitle count only this Mac's
  terminals, which are the ones Quit and End Programs ends. `terminal.list` leaves out an offline
  machine's terminals, so its agents take their workspace from the layout's terminal addresses,
  or the machine's name, and their detail names the machine's state. Only an agent that reports
  OSC 7501 has a state there. A turn that
  ended after the last window closed went unseen, so an idle agent whose turn counter rose since
  then reads Done; one that ended with a window open showed there, so it does not. `MenuBarMenu`
  reads again when it opens and on each status or machine change, and rebuilds while closed; while open it updates each agent row in place and
  disables one whose terminal ended, so no row moves under the pointer. An agent row lands on its
  pane by terminal address, as its notification does. An agent on another machine whose
  terminal no pane or saved layout holds shows disabled, since nothing places that machine's
  terminals in a window. A workspace row reopens the layout when no
  window is open, then activates the workspace holding its `zen.pane` token. Open ZenTerm brings
  the key or first window forward when one is open.
- **A pane tells its terminal how it looks.** `ServerTerminalLink` sends the theme's
  background, foreground, cursor and 16 ANSI colors and the cell size as `FACTS` on attach and
  on each change, focus as `FOCUS`, and query replies as `AUTOMATIC_INPUT`, so the server
  answers the program's color, palette, color-scheme and pixel-size queries while no pane is
  attached. Palette indices past 15 are libghostty's built-in colors on both sides, since the
  app never sets `palette-generate`. A reply made while
  the stream is down is dropped. The server repaints a reattached pane with the program's last
  OSC 7501 report.
- **A server terminal reports what a pty would.** `ServerConnection.watchTerminals` subscribes
  to the server's events on each connection, and `TerminalServer` hands each surface its
  terminal's foreground: its pid answers `foregroundProcessGroupID`, so every reader stays
  backend-blind, and `password_input` turns secure input on and off. Both lag the server's
  half-second poll. The stream's ending carries the exit code to `surfaceDidExit`.
- **An agent with no pane is read from the server.** The same subscription carries each
  terminal's OSC 7501 report and finished-turn count, which zen-server keeps with no viewer.
  `TerminalServer.programStatuses` holds them by address, and the app-level `ServerAgents` is
  their one reader, so they outlast the last window's close. The server relays every added
  machine's reports as `machine/t7`, and keeps an offline machine's last one until it
  reconnects, so the status item and banners cover agents on every machine. Only a program that
  reports 7501 is there: Codex and the screen-reading fallbacks need a pane. `ServerAgents.waiting`
  reads a report as the sidebar does, so `error` waits as `blocked` does.
- **An Agents row on an offline machine keeps its last state in faint ink.** A pane on another
  machine reads its agent from the 7501 reports the relay passes through, as a pane here does.
  While its workspace's machine is offline, by `OfflineMachineGate.offlineState`, the row takes
  the faint treatment that machine's workspace rows take, `NavRow`'s faint ink with a muted chip
  faded, and speaks the machine's state word. Neither Next Waiting Agent nor the agent picker, when it opens,
  counts it as waiting (`SidebarAgentItem.isWaiting`). A machine change renders the Agents list again.
- **The same subscription carries documents and machines.** A `doc` event reaches
  `TerminalServer.onDocumentChanged` with the document's name, version and, for an added
  machine's document, that machine's name. A `missed` notification and every subscribe reach
  `onDocumentsMissed`, since a document read just before the subscribe may have raced a write.
  `TerminalServer.machines` holds each added machine and its state, from the snapshot and the
  `machine` events, or from a `machine.list` poll every 2.5 s when `hello`'s `features` lacks
  `machine_events`. The subscription starts at the first document loaded or terminal started,
  reattached or listed.
- **A waiting agent marks the status item, and a windowless one banners.** While any agent in
  `ServerAgents.waiting` waits, with a window open or not, `MenuBarPresence` draws its template mark with a dot cut into
  the top-left corner, and the resting mark once none waits. `WindowlessAsks` banners an agent
  that starts waiting while no window is open, keyed by its terminal address, and clears the
  banner when the agent stops waiting. A wait that began with a window open had that window's
  banner, so closing the window posts nothing. A click reopens the last layout and focuses the
  pane whose surface the server binds to that address, once the reattach lands.
- **Each machine's layout lives in its server's `zenterm` document.** `LayoutDocument` holds
  that machine's workspaces in order, each with its tabs by key, pane tree, drawers, Scratch and pane floats,
  and each pane's folder and terminal address. A pane's token, and the name, parent and outlive-parent
  flag `zen` gave it, are not stored for a pane with a server terminal: its terminal's `zen.pane`,
  `zen.name`, `zen.parent` and `zen.outlive-parent` labels hold them, so every Mac reads the same, and a
  reattach loads them into the pane's `PaneRecord`, with the `zen.turn-unseen` label of a turn end nobody saw. A pane running directly has no terminal to label, so the
  document keeps its record. `zen.parent` holds the parent's terminal as the child's machine names it when
  they share a machine, and otherwise as `<server id>/<terminal>`, which survives a relaunch and a rename.
  `TerminalServer` turns it into the parent pane's token, for a child that reattaches before its parent once
  the parent's pane does. A relaunch hands each pane the labels its `relaunchTerminals` listing read, before
  the attach, for every machine that listing reached. A record an older app wrote stays in the document
  until the pane's terminal is seen carrying those labels. Once a pane attaches, which for another
  machine's terminal may be when that machine connects, a terminal with none of the three takes them from
  the record in one write, held until its parent pane has a terminal address, and one already labeled keeps
  its own.
  It holds no view state: which window shows what,
  focus, the sidebar and drawer open state stay on this Mac. `LayoutRecorder` captures it on
  main, skips a layout equal to the last one written, and writes it off main one write at a
  time, a second after changes settle or five seconds into changes that never do. A terminal
  address that arrives after its pane counts as a change. Quit captures before the window teardown, ignores
  later changes, and waits at most a second for that write. `TerminalServer.saveDocument`
  writes at the version its caller names and throws `DocumentConflict` when another writer
  moved the document past it. `LayoutSyncSlot` keeps the version, the stored copy and this Mac's
  last capture as the base. On a conflict it rereads, `LayoutMerge` reapplies this Mac's change
  since the base onto the stored copy by workspace key, tab key and pane, and it writes again, up to five
  times. `LayoutTabMerge` tells panes apart by terminal address or page token: a pane either Mac added
  stays, one either Mac closed goes, and a terminal both placed is held once, in the tree over a drawer
  over Scratch over a float. When both filled one drawer or Scratch, this Mac's pane keeps it and the stored one joins the tree. An
  older app drops a Scratch terminal from what it writes, so its absence there closes no pane the other Mac moved out. A pane one Mac
  moved to a drawer or Scratch goes back to the tree when the other closed every other tiled pane. A tab or workspace one Mac closed stays with only the panes another added to its trees
  meanwhile. A workspace this Mac moved goes to its new place, and its worktrees opened elsewhere go with it, after the ones open here in this Mac's order. When both changed the tree,
  matching split axes and the same ordered, unique terminal addresses or page tokens let each
  divider merge on its own. A stored resize wins
  a conflict on that divider. Pane metadata changes do not count as resizes. Neither does the rounding a ratio
  picks up on each server it passes through, which every layout comparison ignores (`LayoutDocument.Pane.isSameRatio`).
  If the trees differ in shape or pane order, the stored tree supplies the ratios.
  The base is this Mac's capture, never the merge, so a merge reads only this Mac's own
  edits as its change. Any field change an older app cannot ignore bumps
  `LayoutDocument.currentSchema`, since apps of several versions write the same document. A
  schema 1 document migrates on read: its SSH host workspaces drop and a tab with no key gets
  one. A document of a newer schema is never written, so the recorder skips every write that
  launch. An older or missing schema, or a damaged document, reads as unreadable and logs why.
- **This Mac reads and writes every added machine's document.** The local server relays it with
  `on: <machine>`. A document stores its own machine's terminals as that machine's server names
  them, `t7`, and another machine's as `<server id>/<terminal>`, as `zen.parent` does, since each
  Mac names a machine its own way. The app reads them as its server names them, `air/t7`, and
  writes them back in the stored form (`LayoutDocument.seen` and `stored`), its own document
  included. A server id this Mac does not know keeps its stored form both ways, so a write never
  erases it. `WorkspaceController.machineID` is the id of the
  machine whose document holds a workspace, which a rename keeps. `LayoutSync` keeps one
  `LayoutSyncSlot` and `LayoutRecorder` per machine id, each capturing only that machine's
  workspaces, so an edit writes only its machine's document. The server takes an id wherever it
  takes a machine's name, and answers with addresses under the current name, so the app resolves
  a name only to qualify an address, start a pane or show it. A rename moves `TerminalServer`'s
  addresses to the new name, and launch lists the machines before it restores, so a copy kept
  under an old name shows under the new one. A `doc` event above a slot's version, a `missed` and a machine turning
  connected reread that slot, and a machine coming back then writes what changed here while it
  was away. An event at the slot's version is the echo of its own write. A reread that changes the
  stored copy, or a write that merged onto another writer's change, shows that copy live through
  `AppDelegate.applyLayout`, one document at a time. A pane, drawer, Scratch or float that names no terminal yet is
  its writer's to start, so the copy shown leaves it out until that app names one, keeping what this app shows there
  (`LayoutDocument.withholdingUnnamed`, `withholding_unnamed` in `zenterm-core`). The Linux app applies it to every
  document but a machine's first after its launch, which it restores whole as a launch does. `IncomingLayout`
  first hands over what moved: `LayoutRelocation` plans, from the document and what every window shows, each open tab,
  tiled pane, drawer pane, Scratch pane and float the document lists in another container and no longer in its own. Then every window
  releases, places and closes in turn (`WindowLayoutChange`), so nothing closes before its new container holds it. A
  released pane waits live in `LayoutTransit`, and the tree, drawer, Scratch or floats that list it take it from there. A thing that
  changes window is detached instead and built again under the same token, and its Scratch is adopted. A new workspace builds as a restore builds
  it, in the window holding its machine's others, else the key window. Each window's workspaces take the
  document's order. Windows that share a machine cannot show that order across them, so a launch takes their order as
  its slot's base and never writes it as a reorder. A workspace or tab the
  document lost closes through the local close path, its surfaces and tab-scoped tool floats
  detached first so no terminal ends. A workspace gaining a tab resolves as a restore resolves
  it, so the tab takes its config. A pane the document adds, and at launch every pane of another
  machine's workspace, takes the token its terminal's `zen.pane` label carries, the one the Mac that added it gave it, unless a live pane here holds
  it. A kept tab takes the document's pane tree: `PaneCanvasController.apply` keeps the pane and
  surface of each address that stays, takes each one `LayoutTransit` holds, attaches each new address, and detaches
  each pane that left.
  The tab then takes its main pane from the document's recipe, and keeps its own when the document
  holds no recipe.
  A drawer or pane float the document adds to a kept tab, on an address the tab does not show, opens
  hidden as a restore opens it. A drawer takes the terminal the document names in place of another, which detaches, and
  keeps its own when the document names none. A pane that moves into a drawer shows it. An added pane attaches as an adoption does, so a terminal
  gone meanwhile ends it rather than starting a fresh shell. Scratch follows the drawer's rules, but stays hidden when a pane moves in. A page the document adds to a drawer takes the
  edge from a shell, which detaches, and a drawer's page the document dropped closes. Whether one shows stays per Mac, so in an open drawer a page that replaces a page shows,
  and so does a terminal that replaces any pane.
  `LayoutRecorder.applying` then takes what the app shows as written and the slot takes it as its
  base, so the change is never written back. A change of this Mac's not yet written stays
  unwritten through the apply and writes merged onto it. A document readied for a slot that was
  retired or reread meanwhile never reaches the app. Each readable document
  read from or written to a listed machine replaces its entry in `LayoutCopies`, this Mac's copy
  in defaults, keyed by machine id. A machine the server stops listing loses its copy and its
  slot, and a renamed one's copy takes the new name. Another machine's workspace keeps its document's configured flag and
  worktree, since this Mac's workspaces file and repos are not that machine's. Its tabs keep
  their document's recipe, and take their drawer commands and environment from that machine's workspaces file
  the first time it connects after the restore (`MachineRecipes`). A pane already running keeps the
  environment it started with. The workspace keeps the entry it read, so a tab another Mac adds later
  takes its recipe and environment from it. A read that fails tries again
  once the machine drops and connects again. A file that no longer lists the workspace drops its
  tabs' recipes, as this Mac's does. A machine whose
  document, or copy, has a newer schema is in `newerLayouts` until it is removed, and
  `AppDelegate` renders every window's sidebar when that set changes.
- **The GUI launch owns onboarding, not session restoration.** `OnboardingNavigation` records the
  current screen by name on entry, and completion on Skip or finish. `OnboardingProgressStore`
  keeps the two under separate defaults keys, so a late step write never undoes completion. With
  no name saved, it reads the number the first onboarding kept. Folder choices are staged
  in order in the launch store. Help brings an open tour forward or starts a replay without
  that store. Finish and Skip wait for a session window. With staged folders they also wait
  for restoration, recheck the local paths and reuse open workspaces across windows. Canceling
  the wait keeps the choices. New workspaces use a matching configuration if it exists,
  without writing one. Only the untouched launch Home can be retired. Agents starts the local
  executable check off the main actor. Ready reuses that check, even while it runs, and reads
  integration state after Continue. A visit that resumes at Ready starts its own check.
  A failed probe offers a retry. Start rechecks the displayed agent and local path. It keeps a
  configured workspace's tab layout and adds an agent tab, and uses the first pane for a new
  unconfigured workspace. The lesson needs a connected agent, and its row leads to Agents without
  one. Start opens the staged folders, then one local workspace whose first program is the app's own
  `zen lesson <agent>`, by path, because an older `zen` can come first on `PATH`. It checks the pane's
  `HC_TERMINAL_ID` and replaces itself with the agent, passing `/zen-start --pane` with that address
  written out. Nothing is typed into the pane, so a question the user's shell asks at startup waits for
  the user. Their shell follows when the agent exits. Home stays when the lesson opens no folder. The footer completes setup without starting an agent.
  `OnboardingPresentation` orders its own `ShowcaseWindow` before the launch windows, which
  open behind it. It uses the remembered frame, or a centered 3:2 window if none exists.
  The launch tour gives its final frame to the session it reveals before the dissolve.
  Quitting during setup saves the frame for resume. Help replay takes its frame from the
  source window and leaves session frames alone.
- **A card over the showcase takes its keyboard.** `ShowcaseWindow.presentCard` pins one `ModalOverlay` over
  the content and the footer. Tab stays in the card, and Return and the arrows change no step. A step that
  changes under it leaves the keyboard alone. When the card leaves, focus returns to where it was, or to the
  footer if that view no longer takes it. Closing the window tears the card down, and its setup runs on.
- **Showcase owns window focus and the lifetime of each mounted screen.** The onboarding
  coordinator owns navigation and consent. The example pickers bind `PaletteOverlay` to fixtures.
  The workspace sample shares the setup list of open workspaces, closed configurations and
  staged folders, deduplicated by machine and path. Samples never act on a live workspace, shell or agent.
  Input stays in the tour window. Unmounting cancels the screen's timers and observations. The
  welcome screen's stage outlives its own screen: it draws under the first step until its cards land
  on that step's two cards, which are the panels of its `BrandLanding`, or until that step unmounts.
- **Every step after the welcome is two cards on one `StepStage`.** An `OnboardingStep` gives the
  left card's words and mounts the right card's view. The stage stays up across steps. It swaps one
  `StepPair` for the next, and holds a pair on its way out until that pair's animation ends. A press during a
  move starts the next one from where the cards are drawn. Motion and the pool of light only
  move layers, so neither lays a card out.
- **Launch restores the layout before it records one.** A second instance of the flavor, which holds no flavor socket path, opens one fresh window
  and never reads or writes the document. Otherwise `AppDelegate` waits for `TerminalServer.loadDocument` or its time budget before opening a terminal window, and makes the
  `LayoutSync` only after the restore, so its first write never replaces a layout it has
  not read. Each slot starts from the document and version the restore read, so a write another
  Mac made since then merges. Another machine's workspaces restore from `LayoutCopies` with this
  Mac's, with no wait on that machine. A machine this Mac showed nothing of starts from an empty
  base, so its first write here never removes its workspaces. A load slower than `layoutLoadSeconds` opens a fresh window. The late layout closes
  that window if `WindowController.isUntouched` holds and its frame matches the opening frame
  or the one the tour gave it. In that case the replacement inherits any tour frame.
  Otherwise both windows stay open. A pane counts as touched once `TerminalSurface.hasTakenInput`
  reads true: a served surface learns it from its write callback, and one with its own pty from
  `GhosttyInput`, the only place TerminalKit may call libghostty's key, text, mouse button,
  clipboard completion and binding action functions. No document, an empty or unreadable one, or an unreachable server opens
  one fresh window. A load that fails is retried, and nothing is recorded until one answers.
  `LayoutRestore` pairs the document with `LayoutViewMemory`, the view
  state the recorder's capture writes to this Mac's defaults: each window's frame,
  workspaces by key, sidebar, active workspace, the active tab and each tab by tab key, and per
  tab the focused pane by terminal address and the open drawers. Schema 1 view state paired tabs
  and panes by position, so it converts against the document the same launch reads. A window's workspaces take the document's order, since
  another Mac may have moved one. A workspace no window claims joins the last window. A tab's
  `recipe` names the configured tab it was built from and the pane its main command runs in,
  and only that command reruns, there, in a pane whose terminal is gone for good.
- **A restored pane reattaches to its terminal.** The restore reads the server's in-memory event
  snapshot beside the document load, with no wait on added machines. A pane whose address is still live keeps it, takes the
  token its `zen.pane` label holds, and `TerminalServer.reattach` shows that terminal with
  10,000 lines of scrollback. The link holds the address from the first call, so the
  recorder's first write keeps it. A pane whose program exited or was killed
  (`ServerTerminal.endedForGood`) closes, as it does in a running app: `LayoutRestore` drops
  it, a tab closes with its last pane and its drawer and float pane terminals are ended, the
  view state follows the panes left, and a restore that leaves no pane opens one fresh window.
  A recipe's main pane stays and reruns its command. The server drops an ended record after a
  day, but never reuses an address, so it answers `not_found` with `removed` for one it ran and
  dropped: `TerminalServer.removedTerminals` checks each recorded address on this Mac the snapshot leaves out,
  and those panes close the same way. The document records the server store's `core.id`
  (`TerminalServer.coreID`). A store made anew, such as one copied to another Mac, numbers its
  terminals from the start again, so under another `core.id` every pane starts fresh and nothing
  closes. A pane whose terminal the server lost
  without keeping it, or holds no record of, gets a fresh
  token, no name or parent, and a shell in its saved folder; an unanswered check attaches anyway.
  A reattach whose attach the server refuses as finished or unknown follows the same rule: an
  exited or killed program shows what it left and ends the pane, and any other runs the pane's
  command in a new terminal on the same surface, drops input typed for the old one, and ends the
  pane when that run is refused. Another machine offline at launch lists none of its terminals,
  so its recipe's main pane reattaches by address. When that attach is refused as exited or
  killed, `MachineRecipes.rerun` waits for the machine's workspaces file and answers the main
  command, or a shell when the file names none or cannot be read, and that runs in a new terminal. A reattach that
  fails leaves the program running, and a pane closed before its reattach lands ends it.
  `NavRegistry.mintToken(restoring:)` keeps a restored token and mints above it, and gives a
  fresh one when a live pane already holds it.
- **A live terminal no pane shows is adopted, whenever it appears.** The launch places the
  ones its listing finds. After that `TerminalServer.onTerminalsAppeared` runs when the
  server's events report a terminal started, restarted or relabeled, and when a connection
  starts, and `OrphanPlacer` lists the terminals again: the events say when to look and the
  list says what runs. It lists again once another writer's layout shows (`LayoutSync.onShown`),
  since that can open the workspace or tab a terminal waits for. `OrphanPlacer` reaches each
  window through `OrphanAdopter`. The listing
  covers every machine, and another machine's terminal is adopted only when it carries a
  `zen.place` label, only into that machine's workspaces, and never into Recovered or the active
  workspace. A `float` is the exception. It joins the tab its `zen.tab` names on any machine
  (`OrphanPlacement.admits`), so a helper a `--machine` run starts opens under its parent. While another instance of the flavor runs, whose
  panes share the session, the listing places nothing, and the launch takes only the terminals
  and Scratch labeled with a tab it restored and ends no Scratch. A terminal is
  skipped while a pane shows it or waits to reattach to it, while a live pane holds its
  `zen.pane` token, and while it is withheld (`TerminalServer.isWithheld`): the app asked it
  to end and has no answer yet, since a closed pane's terminal stays listed until its program
  exits, or it refused a pane's attach. Only an address tells whether another machine's terminal
  shows, since its token is another Mac's. `zen.place` (`PanePlacement`) says where it goes:
  `right:<address>` or `down:<address>` splits the tree pane showing that address in the tab its
  `zen.tab` label names, read as `zen.parent` is read, then falls back to a float when
  `zen.parent` is set. Without a
  `zen.tab` it splits nothing. Only `tab` makes a tab under its `zen.tab` key: a float or split
  whose tab is not here waits unplaced until a layout brings that tab, since a tab made here
  under the key would merge its pane into the real one's tree. A terminal with no
  `zen.place` and a `zen.tab` whose `zen.started-by` names another app's server waits unplaced
  even when its tab is open here, so a float adoption never races and overwrites that app's
  split or drawer write. `workspace` makes
  an unconfigured workspace under its `zen.workspace` key, in the window holding the workspace its
  `zen.opened-from` label names, else the key window. The label decides, since a server event and
  `pane.place` can each place it first. Those place before the rest, so a tab `zen`
  opened in it before an app attached joins it. Only the Mac the
  terminal runs on decides its tab is gone (`OrphanPlacer.reopening`): its own placements failed,
  its own layout document is current and holds no change this Mac has not written
  (`LayoutSync.settling`), for a float or parented split no current document holds the tab and
  the one holding its `zen.workspace` lacks it or, with none holding that workspace, every added
  machine's document is current (`OrphanPlacer.fate`), and `LayoutRecorder.longestWait` has
  passed since the terminal was first seen, since another Mac's write lands that
  late. It then opens as a new tab in its `zen.workspace` when the document holds it and a window
  here has it open, else in the document's first workspace open here, else in Recovered. A missing document holds no tabs. A version heard
  of but not yet read holds the decision like an unwritten change. `LayoutSync` rereads a
  document whose read or write failed, and the pass rechecks, each with backoff while either is
  out. An unreadable document, or one a newer app wrote, decides nothing
  and waits for a document change without polling. That tab's key is hashed from the gone one's
  (`Orphan.reopeningItsGoneTab`), so a late copy of the gone tab never merges over it, and every
  other Mac joins the reopened tab under that key. A terminal on a machine where no app runs never
  has its tab decided gone, so it stays unshown. `workspace` opens as a new tab in
  the workspace its `zen.workspace` key names when one is open, else as a new unconfigured
  workspace under that key, at the terminal's folder and named by its `zen.title` label, with the
  tab keyed by `zen.tab`. It never joins a configured workspace by its folder. Another machine's
  terminal makes a workspace only with a `zen.workspace` key. The adopting window records it like any change, so the app stays the one writer of pane
  trees. A `float` placement or a terminal carrying `zen.parent` opens as a float
  pane in the tab its `zen.tab` label names; any other `tab` or unlabeled terminal opens as a
  new tab in its `zen.workspace`, taking `zen.tab` unless it is this Mac's terminal and a tab
  with that key is open in any window, in which case `OrphanPlacement.tabKey` hashes `zen.tab`
  with the terminal's address. Another machine's terminal opens a new tab only with a `zen.tab` key, so every Mac
  adopts it into the same tab, and the merge of their writes holds the terminal once. Failing both, one with a
  `zen.pane` token opens as a new tab in the first window's active workspace. One with no
  token and no `zen.workspace` takes the configured workspace whose folder holds its working
  folder, the deepest one in any window, compared with symlinks resolved off the main
  thread. Failing that it opens in Recovered: one unconfigured workspace in the home folder,
  found in any window and across relaunches by its fixed key
  (`WorkspaceController.recoveredKey`). Nothing placed is selected. An adopted terminal that
  ended before its pane attached closes the pane, where a restored pane starts a fresh shell.
- **A live Scratch terminal the layout does not name reattaches as its tab's hidden Scratch.** The window holding the
  tab its `zen.tab` label names attaches it at the Scratch card's size, so it counts as a
  running float in that tab like any hidden Scratch, and the next toggle shows it. One with no
  tab label or whose tab did not come back is ended, as is any
  other tool float's terminal a crash left, since no pane holds it. A Scratch
  the tab opened while the load ran late gives way to it, as the fresh launch window does, and
  the restored one shows in its place if it was showing. One that has taken input stays, and
  the restored one joins the end of the tab's layout, or opens as a tab when the layout has no room. So does a
  second one found for a tab, as two Macs can each start one. Another machine's Scratch and tool
  floats follow the same rules, but only the ones this app started (`zen.started-by`), since
  another Mac's app runs its own on a shared machine. Each machine gets that pass once a launch,
  never again on a reconnect: on the first listing after its own layout document settles
  (`LayoutSync.settling`) and shows, since a cached copy may lack the tab a Scratch belongs to,
  that holds at least one of its terminals, since the server leaves a machine that answers late
  out of a listing. A listing without one rechecks with backoff, and the third passes it anyway,
  since a machine that runs nothing lists nothing. A reread whose document the windows do not
  show yet reads as catching up.
- **A dev build has a server of its own.** `ServerIdentity` derives the session from
  `SocketFlavor`: the release app takes the default session, any other flavor a session of
  its name. An app runs the server in its `Contents/Library/LoginItems`, a bare build its
  worktree's `Server/zenterm-server`. Add Machine passes the build's session too, so a build
  reaches its own session on every machine it adds.
- **A served pane keeps the server's scrollback.** `TerminalServer` starts each surface it
  serves with `scrollbackLimitBytes`, 10 MiB, the `history_mb` default ZenTerm Server is
  built with, so a pane scrolls back as far as its terminal keeps, before and after a
  reattach. A direct pane keeps ghostty's own limit.
- **`bin/measure-server-budgets` holds a server pane to its budgets**: throughput, keystroke
  echo, attach time, replay size and server memory. Throughput and echo are measured beside
  a direct pane in the same run. Echo alternates keystrokes between the two panes over three
  rounds and holds the median round to its budget. The script and the
  `Server performance budgets` CI step run `ServerTerminalBudgetTests` with
  `ZENTERM_MEASURE_SERVER_BUDGETS=1`. The CI step runs on pushes to main.
- **Its tests run the ZenTerm Server build** (`Server/zenterm-server`, or the binary
  `ZENTERM_SERVER_PATH` names) and skip without one. Each test runs its own server, with
  its own `HC_SESSION`, state and config under `/tmp`.

## Invariants that will bite you

- **Closures capture by id, never by object.**
- **Unified focus is chrome-owned.** `TabController.focusedPanel` is the source of truth.
  The sidebar holds focus as the first responder on a row and leaves `focusedPanel` alone,
  so Esc, ⌘⌥→ and collapsing return to that panel through `restoreFocusToActive()`.
- **`HostWindow.isReleasedWhenClosed = false`**, or close underflows the retain count.
- **`ShellLaunch.program` re-arms zsh's `ZDOTDIR`**, or an `exec`'d shell loses shell
  integration (no OSC 7, no prompt marks, broken `isBusy`).
- **`ShellLaunch.program` brackets an *agent* program in its own OSC 133 `C`/`D` marks.**
  The wrapping `-c` shell runs no prompt hook, so without them the agent's exit reports
  nothing and an agent that exits before the first busy poll sits in the Agents list
  forever. Both marks are needed: libghostty drops a `D` that no `C` preceded. The `D`
  mark carries `$?`, or `$status` under fish. A program whose exit closes its pane is marked
  too, for its exit code. Other programs stay unmarked, or every workspace program would
  reach `commandFinished` and toast on exit.
- **`ApplePressAndHoldEnabled` is registered false at launch**, or the accent popup leaks
  keys into the shell.
- **`GitRepo.probe` reads root, branch and HEAD file from one `git rev-parse --absolute-git-dir
  --show-cdup --show-toplevel HEAD --abbrev-ref HEAD`.** `--show-cdup` keeps the root in the
  folder's own spelling, where `--show-toplevel` resolves `/var` to `/private/var`; the resolved
  root wins only when a symlink inside the repo moved the folder. An unborn branch fails that call
  after printing the paths, so only it asks again for the branch. It **refuses the machine's home as an enclosing repo**, or dotfiles at `~` claim every
  folder under it. Its answer has three states: a repo with its facts, not a repo, or a failure
  that carries the error, such as a timeout, a machine out of reach, or a checkout git will not
  trust. Only git's "not a git repository" and a folder that is gone read as not a repo, so git runs
  with `LC_ALL=C`. A failure is never a
  folder outside a repo: `GitRepoStatus` keeps the last known state, `WorktreeStore` throws the
  error, and a tool float opens so its run shows why.
- **The `workspaces` file loads off-main** (`ConfigLoader.loadWorkspaces`). A card that
  renders it is built after the load. `WindowFormsCoordinator` tracks the press in between.
- **Interactive git probes go through `GitRepoStatus`.** Its branch probe runs on every title
  poll, so it runs git only when the answer can have changed: on this Mac when the HEAD file's
  modification time moves, or for a folder outside a repo when the nearest `.git` at or above its
  resolved path changes, a walk given one second and one at a time per folder, and elsewhere, or after a failed probe, once per
  `WindowController.remoteBranchProbeInterval`. A folder it has not seen probes at once. It keys its cache by machine and
  folder, resolves the enclosing repo and branch (`GitRepo.probe`), and runs churn
  (`git --no-optional-locks status --porcelain=v2 --branch`, repo-wide) on `churnQueue`
  (width four) with per-caller cancel tokens. A cancelled token's `Subprocess.LaunchGate` refuses
  git on this Mac, and a spawn the cancel overtakes stops its child on the probe's thread, so cancel never waits
  on a spawn. Every view that starts git status work keeps its token and cancels it when it goes: the sidebar in
  `shutdown()`, the picker and Settings on dismiss or window teardown (close and quit alike), a float's repo probe in `cancelPendingOpen()`,
  and the worktree card's options read when its load ends (`PendingModal`). No probe fetches. It also remembers each
  workspace's last worktree listing, read once at launch and again on every picker open, so
  the workspace picker opens with its worktrees and re-lays-out only when a listing changed. A failed read answers
  with its error and is never remembered as no worktrees. A folder outside a repository has none, and so does any folder
  on a Mac without git.
- **A float open is cancellable during its repo-root probe** (`cancelPendingOpen()`).
- **Palette rows are reused**, so they never carry an index; order is the stack's arranged
  subviews.
- **Swift's sort is not stable**, so floats sort by `(order, parse position)`.

## What does not exist

- Restore does not refocus a page. No built-in floats
  besides Scratch, no second backend
  (DEBUG `makeOverride` is for test stubs).
- No smooth scroll. A drag does not scroll the tab bar or the nav.
- `surfaceDidRingBell` is emitted with no consumers.
