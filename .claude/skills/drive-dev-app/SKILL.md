---
name: drive-dev-app
description: >-
  Drive an in-flight `bin/run` dev build of ZenTerm to verify behavior no test can
  reach. Launches the worktree build, proves it contains the change, sends commands
  and chords into its panes, screenshots to inspect state. Manual invocation only,
  never auto-run: it synthesizes OS-level input, so use it when Drew asks for it,
  not because a runbook step looks automatable. Never targets the installed or Dev
  app or a dev build in another worktree.
---

# Driving the dev app (zen-term)

Some behavior is only true in the running app: process teardown across a real pane,
a chord crossing `KeyInterceptor`, anything spanning the chrome and a live shell.
The `runbook` skill covers what to **hand to Drew**. This covers what can be
**verified without him**, which is anything with a machine-checkable outcome (a
process died, a port freed, a window closed).

## Drew invokes this, not you

**Never auto-run it.** A runbook step looking automatable is not the trigger; Drew
asking is. This synthesizes real keyboard input into a real session, and that input
cannot be scoped to one app by the OS. Offer it and wait:

> These three steps have machine-checkable outcomes. Want me to drive them with
> `drive-dev-app`, or would you rather run the runbook yourself?

The same holds mid-run. If a step turns out to need a chord or a command outside
what was agreed, stop and ask rather than improvising input.

The split is the outcome, not the surface:

- **Drive it here** when the result is checkable without eyes: a pid exits, a port
  releases, a file changes, a window count drops.
- **Hand it to Drew** when the result is layout, spacing, motion, color, or focus
  rings. A screenshot proves a thing is on screen, not that it looks right.

## The safety model, and why it is shaped this way

**Both instances present to System Events as "ZenTerm".** Drew runs the installed
app and `ZenTerm Dev.app` daily, and a Claude Code session usually lives in a pane
of one of them. A keystroke goes to whatever is frontmost. Targeting by name will
eventually type a command into the session driving it.

The script resolves its target by executable path. Run it from the worktree
root. It accepts one running `ZenTerm` binary under that worktree's `.build/`
directory. Path aliases such as `/tmp` and `/private/tmp` refer to the same
worktree. Builds in other worktrees and app bundles are outside that directory.
If two builds match, the script reports both process IDs and refuses to drive
either. **Do not add a by-name lookup.**

On top of it: every input action focuses the target and re-confirms the frontmost
pid immediately before sending, and aborts if it does not match. Focus is racy, so
a check performed any earlier is worthless.

## The second guard: what the text is allowed to say

The focus guard stops input reaching the **wrong** window. It does nothing about
dangerous input reaching the **right** one, and this script's total power over the
machine is "put one line in a shell and press Return". So that line is the real
security boundary, and `validate_text` is the guard that matters most:

- **One line only.** A newline is a second command the caller never declared, and
  is how a harmless-looking string smuggles one in.
- **A blunt denylist**: `rm -rf`, `sudo`, `dd`, `mkfs`/`diskutil`, redirection into
  a raw device, `shutdown`/`reboot`, `killall`, recursive `chmod`/`chown`,
  `csrutil`/`spctl`/`tccutil`/`nvram`, `launchctl bootout`, `defaults delete`,
  `git push`/`reset --hard`/`clean`, fork bombs, and `curl | sh`. A runbook fixture
  needs none of these, so a false positive costs a rephrase and a false negative
  costs the machine.
- **No real home paths** (`~/Desktop`, `~/Documents`, `~/Library`). A runbook that
  writes there is doing something it should do from the tool shell instead.
- **`chord` is single-key only**, with an allowlisted modifier set, so text cannot
  arrive through the path that skips validation.
- **Pointer input lands only inside the dev window.** `click` and `hover` take
  window-relative points and refuse any outside the window's frame, read fresh from
  the target by pid, so a stray coordinate cannot reach another app.
- **Refuses to run as root**, caps a session at 200 synthesized actions so a
  runaway loop cannot keep typing, and puts a 10s timeout on every `osascript` call
  so a hung UI cannot wedge the run.

Verify the guards still hold after editing them. `.claude/skills/drive-dev-app/`
has no test harness by design (it would need the dangerous strings on disk), so
regenerate payloads from fragments and check every one is refused.

## On sandboxing: what is and is not possible

**Synthetic input cannot be sandboxed on macOS.** `CGEvent` and System Events post
to the *session* event stream and the OS routes by what is frontmost. Nothing can
scope a keystroke to one process, so containing ZenTerm would not help: the input
originates in `osascript`, not in the app.

Real isolation means a real guest:

- **A macOS VM** (`tart`, Virtualization.framework on Apple Silicon) is the only
  true answer. The Accessibility grant still has to exist, but it exists *inside a
  throwaway guest*, which is the entire point. Cost: a macOS image, the Swift
  toolchain, and a `bin/build-ghosttykit` run in the guest.
- Separate Spaces or desktops are **cosmetic** and provide no isolation.

Until that exists, the guards above are the containment, and they are why the
denylist is deliberately over-broad.

**TCC grants outlive this script.** Accessibility and Screen Recording attach to
the *responsible process*. Every pane runs in the host app's ZenTerm Server, so
for a shell in a pane that is `ZenTerm Server.app` inside the host app's bundle
(`Contents/Library/LoginItems`), not the host app. So once granted, anything running
in any pane can synthesize input and capture the screen. Tell Drew when a session is done if he may want to revoke them
in System Settings > Privacy & Security.

## Prerequisites

The tool shell needs two TCC grants, both one-time, both in System Settings >
Privacy & Security:

- **Accessibility** (send keystrokes)
- **Screen Recording** (screenshots)

**macOS will not prompt for them.** TCC asks once per responsible process, and after
a decision (especially a revoke) every later attempt fails silently: error `1002` on
a keystroke, `-25211` on a UI query. Drew watching for a permission dialog will wait
forever. So grant them one at a time, before anything is driven:

1. **Check both** with `zt-drive.sh preflight`. If both are granted, go on to the flow.
2. **Accessibility first**, if missing: run `zt-drive.sh grant accessibility`, which opens its
   Settings pane. Tell Drew to turn on `ZenTerm Server`, the copy inside the app
   hosting this pane, that no dialog is coming, and to reply **done**. A pane hosted by
   a bare `bin/run` build has no bundled server: its server is that worktree's
   `Server/zenterm-server`, so grant that one. If the server is not in the list, Drew adds
   it with the list's + button: the `ZenTerm Server.app` under the host app's
   `Contents/Library/LoginItems`, or the worktree's `Server/zenterm-server`. The same holds
   for Screen Recording. Then stop and
   wait for that reply. Granting the host app itself does nothing.
3. **Screen Recording next**, if missing: run `zt-drive.sh grant screen-recording` and do the
   same, waiting for **done** again.
4. **Re-run `zt-drive.sh preflight`.** If Accessibility still reads denied, first call
   `AXIsProcessTrustedWithOptions` with `kAXTrustedCheckOptionPrompt` from a small
   compiled Swift program run in this shell. In one run, preflight read granted right
   after this call, with no server restart. If either grant still reads denied after that,
   the server hosting this pane needs a restart before it applies. A restart ends every
   pane's session, so say so to Drew and wait for his call, then re-run preflight.
5. Do not drive anything, and do not fall back to a partial run, until both read
   granted. If he would rather not grant them, hand the runbook over as a checklist
   and say which steps a machine would have checked.

Probe the permission that actually gates input. Reading `name of first process whose
frontmost is true` succeeds **without** assistive access, so an earlier version of
preflight reported "granted" while every keystroke failed and the run drove nothing
at all, printing results for steps that never happened. Touching a UI element needs
the same permission sending input does; that is what preflight now uses.

A tool that reports a result when it did nothing is worse than one that refuses to
start. If a send fails, die loudly.

## The flow

Run everything from the worktree root.

```bash
S=.claude/skills/drive-dev-app/zt-drive.sh

$S preflight                      # permissions + what is already running
$S launch                         # start bin/run and wait for this worktree's dev window
$S verify-symbol drainAllSessions # PROVE the build has your change
```

**`verify-symbol` is not optional.** Drew's Dev app can be hours stale, and a
runbook run against a stale binary tests the bug you are trying to fix and passes
for the wrong reason. Pass any symbol your change introduces.

`launch` waits up to 120 seconds for the dev build to open a window. It reports
an error if the build exits first or the window never opens. Inside ZenTerm it
tries a `dev-build` pane, then a tab if the pane command fails. Outside ZenTerm
it starts `bin/run` in the background and prints the log path.

Then drive it:

```bash
$S run 'python3 /tmp/fixture.py 8931'   # paste a command into the focused pane
$S paste 'needle'                       # paste text into the focused field, no Return
$S chord '\' command,shift              # split a pane (modifiers are required: a bare letter is refused)
$S chord w command                      # close the focused pane
$S key escape                           # a named key: return escape tab space and the arrows
$S click 630 91                         # window-relative points, read off a wshot at half its pixels
$S hover 575 199                        # move the pointer without clicking
$S hold down 12                         # an arrow held for 12 autorepeats
$S quit                                 # ⌘Q
$S shot /tmp/state.png                  # then Read the png to inspect
$S wshot /tmp/window.png                # the dev window only, at 2x
$S port 8931                            # LISTENING | free
$S waitgone 34668 30                    # poll until a pid exits
$S sweep                                # ALWAYS, at the end
```

## Getting the chord right

Read the default from source, then check Drew's config for an override, because a
user keybind **moves** the action and unbinds the default:

```bash
sed -n '/^const MAC/,/^];/p' core/crates/zenterm-core/src/keymap/defaults.rs   # defaults
grep -n 'keybind' ~/.config/zen-term/config                # overrides
```

Never guess a chord and send it. An unknown chord in a terminal is arbitrary input.

## Rules that came from getting this wrong

- **The dev build reads and writes Drew's real config.** Workspaces, remote hosts and
  tool floats are his. Never finish a save, delete or remove: drive a confirm only to
  Cancel, Esc or Space, and leave a form by Discard or Cancel. Copy
  `~/.config/zen-term/` aside first and `cmp` it at the end.

- **Paste, never type.** `zt-drive.sh run` uses the clipboard and ⌘V. Per-character
  `keystroke` silently drops characters on long strings: it once turned `python3`
  into `nepython3`, which failed loudly, but a dropped character in a `rm` argument
  would not. The script saves and restores the clipboard around the paste.
- **Poll for the condition, never sleep and look once.** Use `waitgone` / `port`.
  A fixed sleep is a flake on a loaded machine and a tax on every green run.
- **Bound every fixture you spawn.** A test fixture must not be able to outlive the
  run. Prefer something self-limiting over anything that needs cleanup to work, and
  never `2>/dev/null` a cleanup command: that hides the one failure that matters.
- **`sweep` at the end, every time.** Report what it finds. A leaked process is
  Drew's machine, not a tidiness issue.
- **Quitting the app ends the run.** `bin/run` exits with it, and its pane closes,
  so relaunch to continue. A build that fails closes the pane too: `zen wait <token>`
  (the token `launch` printed) still reads its exit code and last lines.
- **A `zen` typed into the dev build's own panes is the installed app's.** Those
  panes put the installed bundle's `zen` first on `PATH`, and their ghostty
  resources resolve to the installed bundle. To drive a verb this branch adds, run
  the worktree's `.build/debug/zen` by path.
- **No GNU coreutils.** `timeout(1)` is not on a stock macOS. Shelling out to it made
  every `osascript` call fail with "command not found" while the run read as
  proceeding normally. Check a tool exists before depending on it, or hand-roll it.
- **Never `grep -q` on a pipe under `set -o pipefail`.** grep exits at the first
  match, the producer takes SIGPIPE, and the pipeline reports failure despite the
  match. That made `verify-symbol` incapable of succeeding, and the same pattern in
  `validate_text` would have failed **open**, letting a denied command through. Count
  matches instead, so the reader consumes the whole stream.
- **Never a bare `wait "$pid"` under `set -e`.** A non-zero wait aborts before the
  exit code can be read, so the error handler never runs and the real cause is
  swallowed. Use `rc=0; wait "$pid" || rc=$?`.

## Reporting

Report what was checked and what was not. A driven runbook covers the paths you
actually exercised; say plainly which steps were covered by tests instead, and
which still need Drew's eyes. Do not describe a step as verified because a related
one passed.
