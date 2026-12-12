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

Only the Mac a terminal runs on may decide that the tab a float or split waits for is gone (`OrphanPlacer.reopening`). That keeps two Macs from reopening one tab twice. A Linux machine runs no app, so nothing decides, and such a terminal stays unshown. It keeps running, and `zen` can still read, send to, wait on and kill it.

The likely fix: one attached Mac owns each such machine's document for this decision, chosen the same way on every Mac, such as the lowest attached Mac id, with a handover when it detaches. The same ownership covers a tab another Mac saves later than `LayoutRecorder.longestWait`, since this Mac cannot see another Mac's pending write. Decide the ownership first.

## Risks

- **The Linux cross build needs two rustup targets and one flag.** The first link failed with a duplicate `_start` until `-C link-self-contained=no` let Zig supply musl's start files. `mise.toml` must pin the musl targets, or a fresh Mac fails the build.
- **Unknown: whether the Swift static Linux SDK builds `zen` and its `ServerKit` dependency.** Settle it with a build first. Three targets `zen` imports use Apple-only frameworks. CryptoKit: `ServerKit`'s `SocketFlavor`, which hashes the executable's path into the session name; `AgentSetup`'s Claude and Pi setup files; and `WorktreeKit`'s worktree folder suffix. Each needs a replacement that gives the same SHA256 output, or a Linux `zen` names another session and another folder. `proc_pidinfo` and Darwin calls: `ServerKit`'s `RunningExecutable`, `FileIdentity` and `ServerSkew`, and `WorktreeKit`'s `WorktreeServerSessions`.

## Tickets

| Ticket | Repo | Size | Needs |
| --- | --- | --- | --- |
| ZEN-1124 Install Linux from the app's bundled payload: binary, terminfo and shell integration | zen-server | M | |
| ZEN-1125 Build the Linux payloads and ship them in the app | zen-term | M | ZEN-1124 |
| ZEN-1126 Build `zen` for Linux and install it beside the server | zen-term | M | |
| ZEN-1201 Show a waiting float or split whose tab is gone on a machine no Mac runs on | zen-term | M | |

<details>
<summary>Evidence</summary>

- Verified: install is a CLI step, copies the running build when OS and CPU match, and otherwise downloads (`machines.rs:477-526`); with `HC_RELEASES_URL` empty a Linux target fails with `install_failed: … is linux aarch64, and hc 0.1.22 has no release to download` (run against an OrbStack machine).
- Measured: both musl targets cross-built on a Mac from `vendor/zen-server` with the ZenTerm branding, Zig 0.17 from `mise.toml` as `cc` and linker, and `RUSTFLAGS=-C link-self-contained=no`: aarch64 in 101 s, x86_64 in 93 s, both statically linked. 7.5 MB and 8.6 MB; 3.2 MB and 3.4 MB gzipped.
- Verified, OrbStack Ubuntu arm64: the aarch64 binary copied to `~/.local/bin/zenterm-server` ran, `machine add --via 'orb -m zs3linux sh -c'` connected, `machine.list` reported `keeps_running_after_logout: true` and `logout_linger_user`, and the server and holder ran as `hc-serve-*` and `hc-hold-*` systemd user services.
- Verified: `infocmp -x xterm-ghostty` from the app's bundled terminfo, piped to `tic -x -o ~/.terminfo -` on Ubuntu, installed it; `tput colors` answered 256, and a terminal run with `TERM=xterm-ghostty` worked.
- Verified, code: Linux lingering and systemd services (`platform/systemd.rs`); the first SSH start captures the login environment (`platform/linux_login.rs`); a terminal's default `TERM` is `xterm-256color` (`api/run.rs`).
- Measured: to the Linux core, after each of 5 line kills the line was back in 305 to 329 ms, and a key typed after the kill and a key typed after the reconnect both echoed.

</details>
