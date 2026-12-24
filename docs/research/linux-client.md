# Linux client: research report

Researched on 16 December 2026 against zen-term `aa8037d8b`. No decision to build has been made, and
nothing here describes a shipped feature.

Each claim is **verified** (seen in code or run), **measured**, **inferred** or **unknown**.

## Recommendation

Build a second native app for Linux in Swift with GTK 4. Keep AppKit on the Mac. Share the Swift code
that holds state and rules.

Do not fund the full client yet. First run one throwaway test: a Ghostty terminal and a web page in one
GTK window, attached to a live ZenTerm Server session, on real GPUs. Then measure the cost of two real
features on both platforms, and decide.

Three agents (Claude, Codex and Antigravity) researched the question, reviewed each other's results and
agreed on this.

## Design

```mermaid
flowchart TD
    mac["Mac app: AppKit, WKWebView, Metal"] --> core
    linux["Linux app: GTK 4, WebKitGTK, OpenGL"] --> core
    mac --> ghostty
    linux --> ghostty
    core["Shared Swift core: commands, pane tree, tabs, focus, config, theme roles"]
    ghostty["libghostty: one pin, our patches, one new Linux patch"]
    core --> server["ZenTerm Server: shells, replay, stored layouts"]
```

| Question | Choice | Fallback |
| --- | --- | --- |
| UI and language | Swift with GTK 4 | A Rust GTK app over the same Swift core |
| Terminal | A Linux platform added to Ghostty's embedding library | `libghostty-vt` with our own renderer |
| Web panes | WebKitGTK, in the first test and required for a beta | None chosen |
| Layout merge and agent rules | Shared Swift, not zen-server | None needed |
| First system | Debian 13, as a deb. No Flatpak | Ubuntu 24.04, once tested on its GTK 4.14 |

- The core imports no UI framework. It holds pane IDs, and each app holds its own widgets by ID.
- Saved web history needs a tag naming its engine, because a Mac's WebKit data means nothing to WebKitGTK.
  Untagged data counts as Mac data, and the fallback is the page's address.
- Linux paths follow the desktop standard. `zen` and the app must agree on the control socket's folder.

## What is known

| Part | Result |
| --- | --- |
| Swift in GTK's event loop | Main actor work never runs without help, and nothing reports it. A small C bridge fixed that in every run on Swift 6.4.3. The bridge uses private Swift runtime functions. Foundation `Timer` never fires. Full app shutdown is untested. **Measured** |
| libghostty on Linux | The pinned source builds with and without our patches. It cannot create a terminal there, because it accepts only Apple platforms. **Verified** |
| Drawing a frame | Ghostty's Linux renderer can draw offscreen and hand over frames. Nobody has run that through the embedding library. **Unknown** |
| Patch upkeep | Ghostty's maintainers declined a Linux embedding platform in March 2026, so we would carry the patch. **Verified** |
| Web panes | Most needed features passed a WebKitGTK probe with software drawing. A snapshot of a page that was never shown fails. **Measured** |
| Size of the Linux UI | 25,000 to 40,000 lines. **Inferred** from `agterm-linux`, which has 37,452 |
| Feature code written twice | About 91% with no shared core, 30 to 40% with a full one. **Inferred** from three days of pull requests |
| Chrome code that can move today | 5,775 of 60,395 lines. **Measured** |

## First test

Attach to an existing server terminal and compare the result with the Mac. A window that shows a shell can
still be running the wrong one.

| Check | Passes when |
| --- | --- |
| Same session | The server sees one shell, and the grid text matches the Mac |
| Replies | Each terminal query is answered once, with none repeated after a reconnect |
| Reconnect | A running job survives detach and attach |
| Two viewers | A Mac and a Linux window on one terminal agree on who sets its size |
| Drawing | Text is sharp at 1x and 1.5x on an Intel or AMD GPU and on NVIDIA |
| Input | An input method and dead keys work under Wayland |
| Web page | It draws beside the terminal, answers `window.zen` and survives being hidden |
| Event loop | Swift tasks finish or cancel through a full app shutdown |
| Upgrade | The Linux patch moves to a second Ghostty version, and the effort is recorded |

If Ghostty's frames or the patch upkeep fail, or Swift and GTK do not work together, try the fallback above.
If neither is worth its cost, Linux stays a machine you add.

## Keeping the two apps in step

Parity means the same result for the user, the same saved state and the same `zen` answer. Shortcuts and
desktop presentation may differ.

1. Shared behavior and its tests land for both apps in one pull request, with the Mac view.
2. Required checks compile Linux, run the shared tests on both, and run the same `zen` tests against both apps.
3. The Linux view follows within 14 days. At most 10 items may be open. Both numbers are judgment.

The parity list is Swift code: each command is shipped, pending, or never with a reason. A command with no
entry does not compile. No minor release ships while either limit is exceeded.

## Plan

1. **Prove it.** Run the first test. Run the portable packages' tests on Linux in CI.
2. **Share one workflow.** Move splitting a pane into the core, with the same tests before and after.
3. **Measure.** Change that workflow once, then add a second one with restore and a remote machine.
4. **Go or stop.** Go needs a passed test, a measured cost, a rule for server ownership, and a named
   reviewer with Linux hardware.
5. **Build.** A daily build first, then a public beta with web panes, then stable once parity has no
   unexplained gap.

## Open decisions

- Whether to run the first test, and on which Intel, AMD and NVIDIA hardware.
- Whether to separate more state from AppKit files before the go decision. Claude favors it when a feature
  touches those files. Codex and Antigravity would wait.
- Whether our own use is reason enough to build, or outside demand has to come first.
- Who reviews Linux changes, and on which desktop.

## Risks

- **Two installers, one server.** A Linux package and a Mac's ssh install put copies at different paths,
  which can restart the server.
- **Two clients editing one layout.** The shared code must tell a moved pane from a closed one.
- **Shortcuts.** Super belongs to the desktop and Ctrl to the terminal, so Command has no direct match.
- **Hidden tabs and drawers.** GTK may drop a hidden widget's terminal or page.
- **NVIDIA.** Users of other apps report blank web views.

## Herdr's desktop app

Herdr ships one Rust app on Linux, macOS and Windows with GPUI and `libghostty-vt`, on the server core
zen-server was forked from. Codex and Antigravity did not review this section.

- One feature reaches three desktops at once. The cost is a patched UI framework and no web views.
- Open Linux reports cover input methods, window shadows, touch and file paste, which GTK handles. That
  supports GTK. **Inferred**
- Two Linux reports show the server's screen correct and the app's drawing wrong. That makes our own
  renderer a weaker fallback.
- Its app may work with zen-server as it is. Nobody has run the two together. **Inferred**
