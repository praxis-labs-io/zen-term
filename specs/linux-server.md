# Linux server

The plan for the Linux server project. A Mac running ZenTerm adds a Linux machine as it adds another Mac, and works in that machine's workspaces, tabs, panes and agents the same way. The client stays on the Mac: a Linux machine runs ZenTerm Server and `zen`, and no app.

Machines, relaying, each machine's document and `zen`'s machine target already ship, and `docs/architecture.md` describes them. This spec holds only what a Linux machine adds.

Done when a Mac adds a Linux machine with Add Machine, installs ZenTerm Server and `zen` there from the app with no download, and its panes get the same prompt marks, colors and `zen` verbs as panes on a Mac.

## Decisions

- **The Linux servers ship inside the app, built by zen-term.** `bin/build-zenterm-server` builds both static musl targets, aarch64 and x86_64, on the Mac with Zig as the linker. The app carries them in `Contents/Resources/linux/`. Install picks one by `uname -sm`, through the platform mapping the server already has. herdr downloads a release per version instead. ZenTerm departs because its builds turn downloads off, and the ghostty patches the server must carry live in zen-term, so zen-server's release workflow cannot build ZenTerm's server.
- **Install brings terminfo and shell integration.** Install copies a payload folder, not one file: `zenterm-server`, the `xterm-ghostty` terminfo source and ghostty's shell integration. It puts the integration in `~/.local/share/zenterm-server/` and runs `tic -x -o ~/.terminfo`. With no `tic` there, the machine reports no terminfo. Every pane, here or there, still gets `TERM=xterm-256color`, so sudo and ssh find it on any host. The entry is for a program that asks for `xterm-ghostty` itself. herdr departs here: it always uses `xterm-256color` and installs nothing.
- **A machine with no integration runs its shell plain.** That is true today: no prompt marks, so no busy tracking and no exit marks for `zen pane run` there. The install's integration is what closes that gap.
- **Lingering is the server's, already.** On Linux the server runs itself and every holder as systemd user services, tries `loginctl enable-linger` without a password, and reports `keeps_running_after_logout` and `logout_linger_user` in `machine.list`. The Add Machine card shows the `sudo loginctl enable-linger -- <user>` line when that is false. No server change.
- **`zen` ships for Linux beside the server,** built from the same Swift sources with the static Linux SDK and installed with `zenterm-server`. Agents on every machine use the same `zen`, the same skill and the same verbs. herdr's agents use `hc` everywhere; ZenTerm's already speak `zen` and its envelope.
- **The install sets up the agents there.** After installing, it runs `zen setup claude` and `zen setup pi` on the Linux machine, so its agents get the same hooks and skill as on a Mac. The hooks already gate on `$HC_TERMINAL_ID` and call `zen context`, so they need no `plutil`.
- **A Linux server adds no machine,** unless an agent there must reach another machine with `zen --machine`.
- **Out of scope:** a Linux client, Windows and Tailscale.

## Protocol additions

| Addition | Shape |
| --- | --- |
| Install payload | `machine add --install` and `machine update` take the folder for `linux <arch>` from beside the app's server, with terminfo and integration |

## A terminal on a machine no app runs on

Only the terminal's own app used to decide that the tab a float or split waits for is gone. A Linux machine runs no app today, so nothing decided, and such a terminal stayed unshown.

No app owns the decision, and none is asked which operating system a machine runs, since a Linux app is planned. An app cannot see which apps are attached to a machine: the server keeps its connected peers and clients to itself, so an owner chosen by lowest attached id, or a rule that asks whether the machine's own app is attached, needs a zen-server change. Either would still race at an attach or a detach. The machine's document is the one thing every app reads and writes at a version, so it arbitrates:

- Every app showing a machine's document decides alone for a terminal on that machine waiting for a tab in that document (`OrphanPlacer.reopening`).
- Every app opens the tab under the same key, hashed from the gone tab's, in the same workspace: the terminal's `zen.workspace` when the document holds it, else the document's first. Apps that decide at once write the same tab, and the tab-level merge keeps one.
- An app that does not show that workspace waits for the document. A document with no workspace opens the tab in Recovered on the terminal's own machine, and leaves it unshown elsewhere.
- A tab another app saves after the wait takes its terminal back: when a merge finds a tab and the tab reopened from its key in one document, the reopened tab loses each terminal the first holds (`LayoutMerge`). Each of the two tabs is one app's addition, so every write that would hold both passes through a merge.

A helper whose parent's tab is in another machine's document reopens in the workspace named by its label once that workspace's document settles. The late tab and the reopened tab go through the same versioned merge in the parent's document.

## Risks

- **The Linux cross build needs two rustup targets and one flag.** The first link failed with a duplicate `_start` until `-C link-self-contained=no` let Zig supply musl's start files. `mise.toml` must pin the musl targets, or a fresh Mac fails the build.
- **Unknown: whether the Swift static Linux SDK builds `zen` and its `ServerKit` dependency.** Settle it with a build first. Three targets `zen` imports use Apple-only frameworks. CryptoKit: `ServerKit`'s `SocketFlavor`, which hashes the executable's path into the session name; `AgentSetup`'s Claude and Pi setup files; and `WorktreeKit`'s worktree folder suffix. Each needs a replacement that gives the same SHA256 output, or a Linux `zen` names another session and another folder. `proc_pidinfo` and Darwin calls: `ServerKit`'s `RunningExecutable`, `FileIdentity` and `ServerSkew`, and `WorktreeKit`'s `WorktreeServerSessions`.

## Tickets

1. **ZEN-1124: Install a Linux machine from the app's bundled payload, with terminfo and shell integration.** zen-server, M. Its tests use a fake payload folder.
   - `machine add --install` and `machine update` against `linux aarch64` or `linux x86_64` copy the matching payload folder from beside the bundled server, with no download.
   - The install puts shell integration in `~/.local/share/zenterm-server/`, compiles the terminfo with `tic -x -o ~/.terminfo` when `tic` exists, and the machine facts report both.
   - A target with no payload fails with kind `install_failed` and names the platform.
2. **ZEN-1125: Build the Linux server payloads and ship them inside ZenTerm.app.** zen-term, M. Needs ZEN-1124 for the payload folder layout.
   - `bin/build-zenterm-server` builds both static musl targets, aarch64 and x86_64, and their payload folders.
   - `mise.toml` pins the musl targets, so a fresh Mac builds them.
   - `bin/build-stamp` covers the payloads.
   - `bin/release` puts them in `Contents/Resources/linux/`.
3. **ZEN-1126: Build `zen` for Linux and install it beside the Linux server.** zen-term, M. Coordinate the payload layout with ZEN-1124 and ZEN-1125.
   - `bin/release` builds a static `zen` for x86_64 and arm64 Linux, and it runs `zen hello` against a Linux server.
   - The Linux install copies it beside `zenterm-server`.
   - After installing on a Linux machine, the install runs `zen setup claude` and `zen setup pi` there.
4. **ZEN-1201: Show a waiting float or split whose tab is gone on a machine no Mac runs on.** zen-term, M. Reachable in practice once ZEN-1126 lands.
   - A float or split on a machine with no ZenTerm of its own, whose labeled tab is gone, opens as a tab on the attached Macs exactly once. The document holds it once.
   - With two apps showing that machine's document, the document never holds two tabs for it. Both may open the tab locally, under one key in one workspace, and the merge keeps one.
   - A tab another Mac saves more than `LayoutRecorder.longestWait` after its terminal started gets no duplicate.
   - Tested below the window, including two Macs racing.
5. **ZEN-1302: Reopen a helper whose parent's tab is in another machine's document once, when that tab saves late.** zen-term. Extends ZEN-1201.
   - When the parent's tab saves late, both documents together hold one copy of the helper in either write order.
   - Tested below the window, including two apps racing.

<details>
<summary>Evidence</summary>

- Verified: install is a CLI step, copies the running build when OS and CPU match, and otherwise downloads (`machines.rs:477-526`); with `HC_RELEASES_URL` empty a Linux target fails with `install_failed: … is linux aarch64, and hc 0.1.22 has no release to download` (run against an OrbStack machine).
- Measured: both musl targets cross-built on a Mac from `vendor/zen-server` with the ZenTerm branding, Zig 0.17 from `mise.toml` as `cc` and linker, and `RUSTFLAGS=-C link-self-contained=no`: aarch64 in 101 s, x86_64 in 93 s, both statically linked. 7.5 MB and 8.6 MB; 3.2 MB and 3.4 MB gzipped.
- Verified, OrbStack Ubuntu arm64: the aarch64 binary copied to `~/.local/bin/zenterm-server` ran, `machine add --via 'orb -m zs3linux sh -c'` connected, `machine.list` reported `keeps_running_after_logout: true` and `logout_linger_user`, and the server and holder ran as `hc-serve-*` and `hc-hold-*` systemd user services.
- Verified: `infocmp -x xterm-ghostty` from the app's bundled terminfo, piped to `tic -x -o ~/.terminfo -` on Ubuntu, installed it; `tput colors` answered 256, and a terminal run with `TERM=xterm-ghostty` worked.
- Verified, code: Linux lingering and systemd services (`platform/systemd.rs`); the first SSH start captures the login environment (`platform/linux_login.rs`); a terminal's default `TERM` is `xterm-256color` (`api/run.rs`).
- Measured: to the Linux core, after each of 5 line kills the line was back in 305 to 329 ms, and a key typed after the kill and a key typed after the reconnect both echoed.

</details>
