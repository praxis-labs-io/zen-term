# User-ended programs

When the user ends a program in a pane an agent started, the agent's exit note says so. Today a quit, a pane close
or Ctrl-C reads like the program ending on its own, and the agent may start it again.

## Decisions

- **The server owns the fact and the words.** ZenTerm Server records on a finished terminal that the user ended it,
  and writes the note. The app only tells the server what it saw.
- **Three ways the user ends a program, in this precedence:**
  1. `close`: the app ended the pane because a person closed it: the close chord, menu item, close button, a person's
     tab or window close, or Quit and End Programs.
  2. `quit`: the program is an app the pane launched, and a person quit it. The app calls `terminal.user_quit` on the
     pane that launched it, named by `HC_TERMINAL_ID` and `HC_TERMINAL_SOCKET` in its environment, in one plain call
     straight to that socket, so it never starts a server. A server older than the verb refuses it, and the app logs
     that. It counts only
     for an exit the server observes within 10 seconds, on a monotonic clock: a kill, a lost holder or a server stop
     after the quit records nothing.
  3. `keys`: the program exited within 2 seconds of a person's input in the pane. Agent input (`terminal.keys`,
     `terminal.send`, `terminal.interrupt`) and automatic input never count.
- **A person's Quit, not code's.** The Quit menu action counts only when `NSApp.currentEvent`'s CGEvent source pid is
  a hardware source, not a running process. A quit Apple event counts only from the Dock. Code
  (`NSApp.terminate`), AppleScript, Sparkle, `zt-drive.sh quit` and logout never count. A synthesized Cmd-Q runs the
  menu action like a real one, but carries its poster's pid.
- **The keys rule states only what the server knows:** keys came, then the program exited.
- **Who closed a pane travels down the seam.** `TerminalSurface.terminate(by: TerminalCloser)`, `.user` or `.agent`,
  with no default. Control verbs pass `.agent`.

## Protocol (zen-server)

- `terminal.kill` takes `by_user: bool`, default false. A close counts for an end the kill caused, `killed` or
  `exited`.
- `terminal.user_quit {terminal}` stamps a pending quit and answers the terminal's record. It refuses a finished
  terminal with `finished`. A `machine/tN` address routes it to that machine's server. A pending close wins over it.
- Neither verb has a CLI surface: `hc kill` never sends `by_user`, and there is no `hc user-quit`, so
  `docs/commands.md` is unchanged.
- The terminal record, the `finished` event and `WaitResult` carry `ended_by_user: "quit" | "close" | "keys"`,
  omitted when none. A run restart clears it.

## Notes

| Case | zen note | hc note |
| --- | --- | --- |
| quit | `<who> exited with code 0 after the user quit it` | `exited (exit 0, the user quit it)` |
| close | `<who> ended when the user closed its pane` | `exited (killed, the user closed it)` |
| keys | `<who> exited with code 130 after the user pressed keys in it` | `exited (exit 130, after the user pressed keys)` |
| none | unchanged | unchanged |

The last lines follow the note as today. The zen skill tells an agent that a note naming the user means the user
ended the program on purpose: don't start it again unless the user asks.

## Tickets

1. **zen-server: quit and close.** `ended_by_user`, `terminal.kill` `by_user`, `terminal.user_quit`, both notes,
   `WaitResult`, the schema, the SKILL.md line, and the stale `HelperNote` comment in `notes.rs`.
   Done when: a kill with `by_user` gives the close note; `user_quit` then an exit within 10 seconds gives the quit
   note, and after 10 seconds the plain one; a parent's own kill still gives no note; the hc notes match;
   `terminal.get` and the wait carry `ended_by_user`; a restart clears it. Tests use an injected clock.
2. **zen-server: keys.** The 2-second `last_human` rule. Decide with a test whether focus reports (`CSI I`,
   `CSI O`) count. Done when: an exit 1 second after a person's input gives the keys note; automatic input,
   `terminal.keys` and `terminal.interrupt` don't; 3 seconds after gives the plain note; close and quit win over keys.
3. **zen-term: pin, ServerKit, docs and skill.** Move `vendor/zen-server` to tickets 1 and 2. `ServerConnection`
   gains `kill(_:caller:byUser:)` and `userQuit(_:)`, and decodes `ended_by_user`. Update `docs/control-protocol.md`
   and both AgentSetup SKILL.md files. Done when: ServerKit tests against the built server round-trip both verbs and
   decode `endedByUser`.
4. **zen-term: a pane close carries who closed it.** `TerminalCloser` through the seam, every `terminate()` caller
   migrated, UI paths `.user`, control paths `.agent`. Done when: closing a helper with the close chord gives its
   parent the close note; `pane.close` from another agent gives the plain note. One window test for the chord's
   wiring; the rest without a window.
5. **zen-term: the quit hook.** `LaunchingPane`, the `QuitOrigin` classifier, the Quit menu items, the Apple event
   check, and `user_quit` sent off the main thread inside the teardown, with a 300 ms budget, logged on failure.
   First, measure a real Cmd-Q's source pid on a dev build. Done when: Cmd-Q and the Quit menu item on a dev build
   started by `bin/run` in a float give the parent the quit note; `zt-drive.sh quit`, `osascript` quit and
   `NSApp.terminate(nil)` give the plain note; a Finder launch makes no call.

Order: 1, 2, 3, then 4 and 5 in either order. 3 pins 1 alone and 2 lands on the next pin move.
