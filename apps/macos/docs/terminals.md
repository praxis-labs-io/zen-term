# Terminals

How the Mac app gets a terminal, and what catches people out in Ghostty. Our changes to Ghostty, and why each exists, are in the [Ghostty guide](https://github.com/praxis-labs-io/zen-ghostty/blob/main/ZENTERM.md).

## The contract

`TerminalSurface` is what the app needs from any terminal. `TerminalKit` is the only target that uses Ghostty. Something only Ghostty can do stays inside `TerminalKit`, and the protocol grows only for what any terminal could offer. The app gets a terminal from `TerminalSurfaceFactory.make()` and nowhere else.

- **The app never acts on a program's pid.** A pane's program may run on another machine. Read `foreground`, and stop a program with `interrupt()`.
- **`setFocused` is not `focus()`.** The app decides which cursor is lit. The responder chain is wrong while panes are being moved.
- **`setFontSize` takes a size, never a step.** A surface whose size was set this way stops following config, so the app sends `SessionFontSize.points` again after every `applyAppearance`.
- **`surfaceDidFailToStart` arrives later, never inside `start`.**
- **A `TerminalGridPoint` is good for one read.** Rows renumber when scrollback drops some. Keep a `TerminalGridMark`, which follows its cell.
- **`disposition(of:)` can answer `mayClaim`.** That means Ghostty takes the key only if its action does something. Don't treat it as a yes.

## Ghostty's own shortcuts

ZenTerm unbinds most of them. `GhosttyUnboundChords.kept` lists what stays, which is only how keys are typed. `BackendShadowSweepTests` fails if anything else survives, so run it after a Ghostty update. Its check that the terminal is alive must use a shortcut from `kept`, or unbinding that one reads as a dead terminal.

## Config

- **Config is shared by every terminal in the app.** There is no theme per terminal. `updateSurfaceConfig` changes one pane's color scheme, and must carry that pane's font size or Ghostty resets it.
- **Config comes only from files ZenTerm writes.** It never loads the user's own Ghostty config.
- **The `theme` line names two files with only comments in them, on purpose.** Ghostty answers a program's question about light or dark only when `theme` is a pair of different paths. After a Ghostty update, compare `ghostty +show-config` with and without the line. Only `window-theme` may differ.
- **The app's color scheme is set before each terminal is made.** A program can ask for it before the surface's own call lands.
- **`GHOSTTY_RESOURCES_DIR` is always overridden,** because one inherited from Ghostty.app points at the wrong files.

## Threads and lifetime

- **Never free a surface inside `ghostty_app_tick`.** It is a use after free. Those actions wait for the next main turn.
- **Ghostty calls back while it holds its own locks,** for a clicked link and for a changed selection. Taking focus or reading the grid there deadlocks. Handle it a turn later.
- **A feed of output can wait on the main thread.** `GhosttyExternalIO` holds no lock across one. Closing a surface puts off its free until the feed leaves, and never waits for it.
- **Ghostty's hangup misses background jobs and `nohup`.** `ShellSessionLedger` and `ShellSessionReaper` end them by process session, not process group.
- **Quit tears down by hand.** macOS sends no `windowWillClose` when an app quits.
- **Each input event Ghostty needs is its own `NSView` override.** A missing one drops events with no error. Mouse callbacks take modifiers with no left or right side, or every row redraws.

## Two screens on one terminal

A terminal has one size. The server gives it to the viewer typed into last. Until someone types, the machine that started the terminal has it while it shows it, else the viewer that showed it last. Resizing or focusing never takes it.

- **A pane nobody can see never sets it.** `SurfaceVisibility` decides: its tab is behind, its window is minimized, the app is hidden, or the Mac's screen is asleep or locked.
- **A terminal nobody has shown yet runs at 200x120.** A pane split off while the Mac is locked stays at that size until it is unlocked, like one in a tab behind.
- **A pane draws its terminal's size, not its own,** while another viewer has it. `GhosttyHostView.drawnGrid` holds output until Ghostty takes the new size.
- **An attach at the wrong size splits long lines for good,** because the server paints hard line breaks. So an attach waits for the first laid-out size.

## Paste and the clipboard

- **`paste` can't press Return.** A return inside it is typed as text. Call `submit()`.
- **A program never reads the clipboard.** It gets an empty answer, not a refusal, because Ghostty sends no reply to a refusal and the program hangs. `clipboard-read` is `ask` for the same reason.
- **Nothing writes another machine's clipboard.** Files and images go there as files, and their paths are pasted.
- **A path with a control character is never typed.** A line break acts as Return even when escaped.

## Links

- **A link a program sent is not trusted.** `ProgramLinkPolicy` decides what opens on its own, what asks and what is refused, after links and aliases are followed. Ghostty marks such a link `OSC8`. A hover carries no mark, so there a link counts as found in the text only if it is a path on screen (`ShownLink`).
- **A file link is checked against the file it ends at,** off the main thread, on the machine it names.
- **While a program uses the mouse, Ghostty looks for links only under Shift.** `CapturedLinkPointer` adds Shift for that one look. Ghostty ignores a position within a pixel of the last, so it moves the pointer away first.

## Find and scroll mode

- **Ghostty does the searching and owns the selection.** The app draws only the cursor and the flash on a copy.
- **`SELECTION_CHANGED` also fires for the mode's own selections.** Only one that vanishes while the mode holds it means Ghostty cleared it.
- **A scroll report marked `resized` is a rewrap, not output.** No size read on the main thread can tell you that, since reports are queued.
- **Scroll to a row, never by a distance.** Reports trail the terminal, so a relative scroll overshoots.
- **Focus Mode moves focus with no announcement,** so it must end find itself.
- **Find's count shows `total - selected`.** One is the topmost match.

## Limits in Ghostty

- `OSC 1337 SetUserVar` is not implemented. Pane signals use the nav socket.
- Scrolling moves whole rows. The [smooth scrolling spec](../../../planning/specs/smooth-scrolling.md) has the plan.
- A program can recolor only its own pane. After it does, a theme change leaves that pane's background behind.
- It sends no notification for the focused pane in the front window, and no scroll report for a window it thinks is covered.
