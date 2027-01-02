# Linux client plan

Architectural plan for native ZenTerm clients on macOS and Linux. Written on 28 December 2026 against zen-term `39a02e703`. Nothing here describes a shipped Linux desktop app.

Each claim is **verified**, **measured**, **inferred**, or **unknown**.

## Direction

Keep Swift and AppKit on macOS. Build the Linux desktop app natively in Rust with GTK 4 (`gtk4-rs`) and WebKitGTK (`webkit6-rs`). Migrate shared application state and rules incrementally into a shared Rust core crate (`zenterm-core`) beside `zen-server`.

This replaces the 16 December 2026 proposal for a shared Swift core with Swift + GTK 4. See [research.md](research.md) for the full comparison against Swift + GTK 4 and a GPUI rewrite.

## Architecture

```mermaid
flowchart TD
    mac["Mac app: Swift, AppKit, WKWebView, GhosttyKit Metal"] --> ffi["UniFFI or C ABI bridge"]
    ffi --> core["zenterm-core: Rust shared state, layout merge, commands, pane tree, config, protocol"]
    linux["Linux app: Rust, gtk4-rs, webkit6-rs"] --> core
    mac --> ghosttyMac["GhosttyKit: macOS Metal"]
    linux --> ghosttyLinux["Linux terminal: patched libghostty or libghostty-vt GtkGLArea"]
    core --> server["ZenTerm Server: Rust herdr-core + libghostty-vt"]
```

| Question | Choice | Fallback |
| --- | --- | --- |
| Mac UI | Keep Swift, AppKit, `GhosttyKit`, and `WKWebView` | None |
| Linux UI | Rust with `gtk4-rs` and `webkit6-rs` | None |
| Shared core | Rust crate `zenterm-core` linked into macOS via UniFFI (`zenterm_coreFFI.framework` inside `ZenTermCoreFFI.xcframework` + local SwiftPM package, built by `bin/build-zenterm-core`) and directly into Linux | Keep `zen-server` separate from UI state; never put UI state in the daemon |
| Linux terminal widget | Embedded pinned `libghostty` with a separate Linux DMA-BUF patch | Dedicated Linux-only Rust `GtkGLArea` widget over `libghostty-vt` 1.0 (`vendor/zen-server/crates/ghostty-vt`) |
| Web panes | `WebKitGTK` (`webkit6-rs`) on native Wayland, required for beta | None chosen |
| Control CLI (`zen`) | Keep Swift `zen` during early phases, then port to Rust over `zenterm-core` | Keep static Linux Swift SDK `zen` build |
| Distribution | Tarball with signed updater, `.deb`, and AUR. No Flatpak at first | Add `.rpm` or Nix flake after beta |

### Core boundaries

- **`zenterm-core` imports no UI toolkit.** It owns pane IDs, tab IDs, workspace order, split trees, layout serialization and merge, command specs, keymap resolution, focus rules, attention state, page address and menu rules, and control protocol types. Each platform UI holds its own native views keyed by ID and renders snapshots from `zenterm-core`.
- **`zen-server` stays a headless terminal daemon.** It keeps owning PTYs, replay, size ownership, SSH forwards, folder serving, and layout document storage. UI state stays in `zenterm-core`, never in `zen-server`, so daemon stability does not couple to UI churn (**inferred**).
- **Web history carries an engine tag.** `WKWebView`'s `interactionState` means nothing to `WebKitGTK`. Untagged entries count as macOS data, and another engine falls back to the saved URL (**verified** in [research.md](research.md)).
- **Linux paths follow XDG.** Config lives under `$XDG_CONFIG_HOME/zen-term`, persistent state under `$XDG_STATE_HOME/zen-term`, and runtime sockets under `$XDG_RUNTIME_DIR/zen-term`. `zen`, `zenterm-server`, and the Linux app must read the same runtime directory (**inferred**).

## Migration from `39a02e703`

On `39a02e703`, `Sources/` holds 113,876 lines of Swift: 84,015 in `ZenTerm`, 7,873 in `TerminalKit`, 4,146 in `PageKit`, 6,676 in `zen`, and 11,166 across the 9 portable core targets (**measured**). `vendor/zen-server` is already Rust (`herdr-core` + `ghostty-vt`, **verified**).

Work proceeds in gated phases so macOS never freezes and no big-bang rewrite happens.

### Phase 0: Close the remaining Linux and FFI gates

The initial Ghostty embedding spike (`ZEN-1422` through `ZEN-1428` on `origin/feature/zen-1428-gate-2-verify-one-shared-shell-from-linux`, `474505185`) already passed Gates 1 and 2 with limits on 21 December 2026: embedded Ghostty rendered at 2x on Wayland and shared a live shell with macOS, but used CPU RGBA8 readback instead of DMA-BUF and synthetic encoder calls instead of physical GDK input and IME (**verified** in [ghostty-spike.md](ghostty-spike.md)).

Do not fund the full Linux app until the remaining three gates pass on real hardware:

1. **Close the Ghostty spike limits.** Passed on AMD Radeon Vega (`omakase-desk`, 28 December 2026) and Intel Arc B390 (`omakase-xps`, 28 December 2026; **verified** in [desk-handoff.md](desk-handoff.md)): zero-copy DMA-BUF (`1.237 ms/frame` versus `3.736 ms/frame` CPU readback at 1080p on AMD; `fourcc=0x34324241`, `planes=1` on both AMD and Intel), `1x`/`1.5x`/`1.6x`/`2x` scaling, headless Wayland GDK + `GtkIMMulticontext` dead keys and Compose, and zero upstream Zig conflicts rebasing onto Ghostty `7141f98deb` (two months newer). Patched `libghostty` stays the recommended widget; a live physical keyboard + `fcitx5`/`ibus` check on visible Hyprland and NVIDIA verification remain before beta.
2. **`gtk4-rs` + `webkit6-rs` host probe.** Passed on AMD Radeon Vega (`omakase-desk`, 28 December 2026; **verified** in [desk-handoff.md](desk-handoff.md)): `gtk4 0.11.5` + `webkit6 0.6.1` rendered Ghostty DMA-BUF beside two isolated `WebKitGTK 2.54.3` panes with `window.zen.send` round-trips and preserved GL and JS state across `GtkStack` hide and reshow at `1x`, `1.5x`, and `2x`. `gtk4-rs` + Ghostty DMA-BUF + `GtkStack` also passed on Intel Arc B390 (`omakase-xps`). NVIDIA `WebKitGTK` and Intel `WebKitGTK` checks remain before beta.
3. **Rust-to-Swift core bridge check.** Passed on `omakase-air` (28 December 2026, Apple Swift `6.4`, Xcode `27.0`, Rust `1.95.0`, `uniffi 0.33`; **verified** in [desk-handoff.md](desk-handoff.md)). UniFFI's generated Swift compiled with zero warnings under Swift 6 `.treatAllWarnings(as: .error)`, statically linked into `ZenTerm` with zero dynamic `zenterm_core` dependency (`1.04 s` incremental Rust release rebuild), passed `@Suite(.leakChecked)` unit tests (`0.010 s`), passed `bin/check-warnings` (`1769` files), and passed `bin/lint`. **Packaging rule:** wrap `libzenterm_core.a` as a static `.framework` (`zenterm_coreFFI.framework`) inside `ZenTermCoreFFI.xcframework` so its headers never enter `Products/Debug/include/`, where `GhosttyKit.xcframework`'s umbrella header rejects foreign headers, and keep generated UniFFI Swift in a local SwiftPM package so `bin/lint` skips generated code while Swift 6 compiles it strictly.

**Go or stop gate.** Closed on 28 December 2026 (**verified**). All three technical Phase 0 gates passed across AMD, Intel, and macOS, and Drew approved Phase 1 (`zenterm-core`) with UniFFI for the Mac bridge, 1:1 `app_managed` Linux server ownership in `host_app.rs`, and Linux UI reviews on `omakase-desk` and `omakase-xps`.

### Phase 1: Establish `zenterm-core` with the first shared slices

Move pure state and rules from Swift into `zenterm-core` slice by slice, keeping existing macOS behavior and tests passing after every slice. In Linear, this epic is tracked under project **Linux client** (`P-ZEN-112`) with the PR-sized tickets below (1 ticket = 1 branch = 1 PR).

#### Phase 1 tickets

1. **ZEN-1563: Stand up `zenterm-core` crate, `bin/build-zenterm-core`, and Mac UniFFI wiring.** zen-term, M.
   - Adds `core/zenterm-core` Rust crate (`uniffi 0.33`), `core/ZenTermCore` local SwiftPM package, and `bin/build-zenterm-core` packaging `libzenterm_core.a` as static `zenterm_coreFFI.framework` inside `Frameworks/ZenTermCoreFFI.xcframework` with a `bin/build-stamp` check in `bin/run`, `bin/check`, and `bin/release`.
   - Done when: `bin/build-zenterm-core` builds the crate, regenerates bindings and `.xcframework`, and writes its stamp; `cargo test` passes on Linux and macOS; `ZenTerm` links `ZenTermCore` statically with zero dynamic `zenterm_core` dependency; `@Suite(.leakChecked)` round-trip test, `bin/check-warnings`, and `bin/lint` pass in CI.
2. **ZEN-1564: Port `LayoutKit` and move-versus-close `LayoutMerge` into `zenterm-core`.** zen-term, L. Blocked by `ZEN-1563`; unblocks `ZEN-1201` and `ZEN-1302`.
   - Ports `LayoutDocument` and `LayoutMerge` into `zenterm-core` with explicit pane move-versus-close semantics from [headless-machine.md](headless-machine.md), migrates Mac callers onto `ZenTermCore`, and deletes the old Swift merge implementation with no compatibility shims.
   - Done when: all existing `LayoutKit` and `LayoutMerge` tests pass against `zenterm-core` on macOS, Rust tests prove schema round-trips and move-versus-close handback invariants on Linux, and macOS CI passes.
3. **ZEN-1565: Port `PaneKit` and `TabKit` pure logic into `zenterm-core`.** zen-term, L. Blocked by `ZEN-1563`.
   - Ports `PaneNode`, `PaneTree` (ops, moving, dropping, placing, arranging, frames, lookup), `PaneFloor`, `DividerMove`, `PaneDiff`, `TabID`, and `TabList` into `zenterm-core`, keeping view registries in Swift.
   - Done when: all existing `PaneKitTests` and `TabKitTests` pass through `zenterm-core`, Rust unit tests cover divider floors, drop areas, tree operations, and tab ordering on Linux, and macOS CI passes.
4. **ZEN-1566: Port `ControlProtocol` wire schemas and command parity registry into `zenterm-core`.** zen-term, L. Blocked by `ZEN-1563`.
   - Ports control request, response, and error wire schemas, `PaneSendRules`, `ZenEnvelope`, and a compile-checked command parity registry (`shipped`, `pending`, or `never` with a reason) into `zenterm-core`, migrating Swift `ControlProtocol` request, response-envelope, error, wire-framing, and rule codecs onto it on macOS while keeping mirrored `Codable` payloads for `Linux zen` verified by golden JSON tests.
   - Done when: golden JSON wire-compatibility tests pass in both Rust and Swift, every `CommandCatalog` command has a parity entry, `ControlProtocolTests` and `zenTests` pass, and `Linux zen` plus macOS CI pass.
5. **ZEN-1567: Extend `zen-server` `host_app.rs` `app_managed` contract to Linux desktop installs.** zen-server + zen-term pin bump, S.
   - Extends `lookup()` and `serves_from_app()` in `vendor/zen-server/crates/herdr-core/src/host_app.rs` to recognize Linux desktop installs (`/usr/bin/zenterm-server`, `/usr/lib/zen-term/`, `~/.local/share/zen-term/`), matching Mac-to-Mac behavior 1:1.
   - Done when: `hc machine add` connects to a Linux app-managed server without writing to `~/.local/bin`, `hc machine update` returns `app_managed` directing the user to update ZenTerm on the Linux host, and `herdr-core` integration tests cover both paths.

**Phase 1 status.** All five Phase 1 tickets (`ZEN-1563` through `ZEN-1567`) merged to `main` (`1ce5c965`) and passed a live macOS smoke check on `omakase-air` exercising `LayoutMerge`, `PaneKit`, `TabKit`, `ControlProtocol`, and `CommandId::linux_parity` through `ZenTermCore` (**verified**).

### Phase 2: Linux terminal daily driver

Build the core Linux GTK 4 shell over `zenterm-core` and `zen-server` without waiting for every secondary feature. Keep `zenterm-linux` in its own top-level Cargo workspace (`apps/linux/Cargo.toml`) and its Linux DMA-BUF Ghostty patch under `apps/linux/patches/` so Linux UI work never invalidates macOS `GhosttyKit` or `ZenTermCore` caches.

- GTK 4 window, sidebar, tab bar, split tree, drawers, scratch float, pane headers, and drag-and-drop overlays driven by `zenterm-core`.
- Terminal host backed by embedded pinned `libghostty` (DMA-BUF with CPU fallback), attached to `zen-server` with shared size ownership, replay, and reply rules.
- Control socket listener on `$XDG_RUNTIME_DIR/zen-term` so `zen` commands operate the Linux app identically to macOS.
- Linux default shortcut layer with full user rebinding. It follows the Mac `[`/`]`, arrows and `1`..`9` grammar: Alt moves between panes and selects workspaces, Ctrl selects tabs, Alt+Shift selects machines, and Ctrl+Shift opens and toggles. No default uses `Super`, which belongs to the desktop, or a chord that sends a terminal program a control character (Ctrl with a letter or `@ [ \ ] ^ _ ?`) or an Alt+letter.
- Agent status indicators, attention tracking, and D-Bus notifications (`org.freedesktop.Notifications`).

#### Phase 2 tickets

Tracked under project **Linux client** (`P-ZEN-112`) in three dependency-ordered waves (1 ticket = 1 branch = 1 PR):

1. **ZEN-1576 (Wave 1): Stand up `apps/linux/` Rust workspace, `bin/build-linux-ghostty`, and `zenterm-ghostty` DMA-BUF widget.** zen-term, Infra, M, `Model › Pi Astra`.
   - Adds top-level `apps/linux/Cargo.toml` (`zenterm-ghostty`, `zenterm-linux` depending on `zenterm-core`), `apps/linux/patches/ghostty-linux-embedded-frame.patch`, `bin/build-linux-ghostty`, `GhosttyWidget` (DMA-BUF + CPU fallback + fractional scale + GDK keyboard and `GtkIMMulticontext` IME), minimal bootable `zenterm-linux` with `--smoke`, and an Ubuntu CI check.
   - Done when: `bin/build-linux-ghostty` builds pinned `vendor/ghostty` cleanly and skips rebuilds when its stamp matches, `cargo test --manifest-path apps/linux/Cargo.toml` passes, `zenterm-linux --smoke` renders a DMA-BUF frame with zero warnings, macOS `bin/build-stamp` fingerprints are unchanged, and CI passes.
2. **ZEN-1577 (Wave 1): Add Linux XDG paths, config and theme derivation, Linux keymap defaults, and `zen` socket discovery.** zen-term, Feature, M, `Model › Opus`.
   - Adds `xdg`, `theme` (`ChromeTheme` derivation matching the Mac's, with embedded Zen Ink and Zen Paper defaults), `config`, and `keymap` (Linux `Ctrl+Shift` and `Alt` defaults plus user rebinding) to `zenterm-core` with zero new Cargo dependencies, and updates `cli/Sources/ControlProtocol/ControlEndpoint.swift` under `#if os(Linux)` to resolve `$XDG_RUNTIME_DIR/zen-term`.
   - Done when: Rust unit tests cover XDG paths, Ghostty theme parsing, `ChromeTheme` contrast, general config parsing, and Linux keymap rebinding; Swift tests verify Linux XDG socket discovery and unchanged macOS paths; `cargo test`, `bin/lint`, and CI pass.
3. **ZEN-1578 (Wave 2): Implement `zenterm-server` attachment transport and live Ghostty terminal host in `zenterm-linux`.** zen-term, Feature, L, `Model › Fable`. Blocked by `ZEN-1576`.
   - Adds `apps/linux/crates/zenterm-server-client` implementing the `zen-server` binary frame protocol, channel-0 JSON-RPC calls, per-terminal streams with credit flow control, size ownership, and automatic-reply framing, and wires `GhosttyWidget` into a live `zenterm-server` shell host with off-GTK delivery, replay, mouse/selection/clipboard, and OSC 7501 callbacks.
   - Done when: synthetic-child unit tests verify framing, credit, size ownership, disconnect, and detach; a live Linux integration test attaches `zenterm-linux` to a real `zenterm-server` shell, verifies output and replay, and detaches with zero leaks; CI passes.
4. **ZEN-1579 (Wave 2): Build GTK 4 chrome shell over `zenterm-core` (splits, tabs, sidebar, drawers, scratch, headers, layout sync).** zen-term, Feature, L, `Model › Pi Astra`. Blocked by `ZEN-1576`, `ZEN-1577`.
   - Builds the GTK 4 shell driven by `zenterm-core` (`PaneTree`, `PaneFloor`, `ShownSplit`, `TabList`, `LayoutDocument`, `LayoutMerge`, `ChromeTheme`, `Keymap`): theme-derived CSS with zero hardcoded colors, collapsible workspace sidebar, bottom/top tab bar over `GtkStack` preserving live `GhosttyWidget` surfaces, recursive split container with draggable dividers, drawers, Scratch float, pane headers, layout load/save, and capture-phase shortcut dispatch.
   - Done when: controller tests verify every state transition through `zenterm-core`; a live GTK 4 smoke run exercises splits, tab switching without dropping frames, drawers, Scratch, theme switching, and layout persistence; CI passes.
5. **ZEN-1580 (Wave 3): Wire Linux control socket listener, `zen` command handlers, app relay, and parity smoke tests.** zen-term, Feature, M, `Model › Opus`. Blocked by `ZEN-1577`, `ZEN-1578`, `ZEN-1579`.
   - Listens on `$XDG_RUNTIME_DIR/zen-term/control.<flavor>.sock`, routes requests through `zenterm-core::control`, wires `hello`, `view`, `list`, `workspace.*`, `tab.*`, `pane.*`, `action`, and `app.register` relay, marks shipped commands in `CommandId::linux_parity`, and adds a smoke test driving `zenterm-linux` with the real `zen` CLI.
   - Done when: `zen` discovers and drives `zenterm-linux` over `$XDG_RUNTIME_DIR/zen-term/control.*.sock`, `CommandId::linux_parity` reflects shipped Phase 2 commands, and `cargo test`, `bin/lint`, and CI pass.
   - As built: `hello`, `list`, `pane get/read/send` and `pane run` go from `zen` to zenterm-server, as on macOS, so the app answers the `view`, `workspace.*`, `tab.*`, `pane.*` and `action` set. `page.*`, `worktree.*` and `ssh.askpass` answer `refused`. `pane.move` takes `toward` or `float`, and `pane.dock` docks a float. A `float` placement starts the program hidden in a float of the caller's tab, at the float card's size. It opens a tab only when that tab is not open. `bin/linux-app-smoke` is the smoke test. It needs a `zen` built from `de52ead9` or later to find the app by scanning the runtime folder, and older builds find it through `ZEN_CONTROL_SOCK` or `--socket`.
6. **ZEN-1581 (Wave 3): Add pane drag-and-drop overlays, agent status indicators, attention tracking, and D-Bus notifications.** zen-term, Feature, M, `Model › Fable`. Blocked by `ZEN-1578`, `ZEN-1579`.
   - Adds GTK 4 pane and tab drag-and-drop using `PaneTree::slot` and `PaneTree::drop` with accent-tinted `PaneDropOverlay` and `InsertionLine` cues, wires agent status (`working`, `done`, `blocked`) and attention state into headers, tabs, and sidebar rows, and sends `org.freedesktop.Notifications` alerts via `gtk4::gio::DBusConnection` with focused-pane suppression and click-to-focus.
   - Done when: unit tests cover drop targeting, attention transitions, and D-Bus `Notify` payloads; live Linux smoke verification confirms overlays, status roles, and notifications without leaks; CI passes.

### Phase 2.5: Move the rest of the shared rules into `zenterm-core`

Phase 1 moved splits, tabs, layout merge and the control protocol. The core boundaries above also give `zenterm-core` workspace order, focus rules, attention state and page rules, and no phase scheduled them. During Phase 2, Linux wrote its own copies of several, and the core's theme, config and keymap code was adopted by Linux only (**verified** on `19f498fb`).

**Order.** The Linux app becomes usable day to day first, on its own copies where it needs them. This phase replaces those copies. Each page rule moves here before the Linux page that needs it, so web page rules are never written twice. This is a deliberate exception to rule 1 of "Keeping both apps in step", and it ends when this phase starts. Until then, a new Linux rule goes in `zenterm-core` when it can, and never in GTK code.

**Each slice ends with both apps on the core.**

1. The Mac's rules and their tests move into `zenterm-core`, ported from the Swift, not from Linux's copy.
2. The Mac switches to them through UniFFI in the same ticket, and its Swift copy is deleted.
3. Linux switches to them, and its own copy is deleted. Where the two apps differ, Linux follows the Mac. Shortcuts and settings are the exceptions. The two keep their own default shortcuts, keys and spellings, and their own font size. Linux rounds `pane-gap` and ignores the settings only the Mac reads. The core takes a `Platform` value that says which app it answers for.

The tickets are in Linear under the **ZenTermCore** milestone of project **Linux client**, `ZEN-1603` to `ZEN-1633` without `ZEN-1626`, plus `ZEN-1647` and `ZEN-1648`. Each gets its own planning session.

**The order, decided on 30 December 2026.** Work already started finishes. The rest waits until after step 7 of the [house move](../house-move.md).

1. **Link `zenterm-core` into the Swift `zen` on Linux** (`ZEN-1613`). `bin/linux-zen` builds the core as a static library for each musl target and links it into the static `zen` for `aarch64` and `x86_64` (**verified** on x86_64). `ControlProtocol`, `LayoutKit` and `WorktreeKit` import `ZenTermCore` on both systems, and their Swift copies behind `#if canImport(ZenTermCore)` are deleted. A later ticket deletes a Swift copy by calling the core from it, with no Linux condition.
2. **Switch the Mac to rules the core already has and Linux already uses:** naming (`ZEN-1603`), command identities (`ZEN-1612`), shortcuts (`ZEN-1618`), config (`ZEN-1630`), theme (`ZEN-1611`). The Mac's tests decide whether the core's version is right.
3. **Replace the rules Linux wrote for itself,** in full or in part, with the Mac's:
   - Agents: `ZEN-1623`, `ZEN-1605`, `ZEN-1616`, `ZEN-1617`, `ZEN-1615`, `ZEN-1624`, `ZEN-1607`, `ZEN-1625`. Linux has no agent detection of its own, and `ZEN-1605` moves the Mac's.
   - Workspaces, machines and the sidebar: `ZEN-1604`, `ZEN-1606`, `ZEN-1629`, `ZEN-1648`.
   - Palette and pickers: `ZEN-1631`, `ZEN-1632`.
   - `zen` commands: `ZEN-1609`, `ZEN-1620`, `ZEN-1619`, `ZEN-1627`.
   - Tool floats: `ZEN-1647`.
   - Layout, last because a mistake there can lose tabs and panes: `ZEN-1608`, `ZEN-1610`, `ZEN-1628`, `ZEN-1622`, `ZEN-1621`.
4. **Web panes run beside steps 2 and 3, on a second track.** Linux has no page code to replace, so its pages wait only for the page rules, and the page rules wait for no other slice:
   1. `ZEN-1614` moves the page address rules into the core.
   2. `ZEN-1654` shows a website or a `localhost` page in a Linux pane.
   3. `ZEN-1665` recovers a page whose web process crashed and names missing media packages.
   4. `ZEN-1655` shows local files and agent pages.
   5. `ZEN-1633` moves the page menu, link and download name rules into the core, then `ZEN-1656` adds the menu, downloads and find on Linux.
   6. `ZEN-1657` opens pages from other machines.

**Until this phase ends, Linux gets no new rules of its own.** A new rule goes in `zenterm-core`. A rule the Mac already has is ported from the Mac's Swift. `core/ownership.json` names each rule's ticket, core module and old copies, and `bin/check-rule-ownership` holds it: each ticket sets its row to `moved` when its copies are gone.

**The server client is a duplicate with no ticket.** `ServerKit` in Swift and `zenterm-server-client` in Rust speak the same protocol (**verified**). Decide on it after step 3, because every terminal depends on it.

**Port `zen` itself last** (Phase 5). The same Swift source runs on both systems, and it shares `ServerKit`, `ControlProtocol`, `WorktreeKit` and `LayoutKit` with the Mac app, so porting it first would add a second copy of them (**verified**).

### Phase 3: Web panes and desktop integration

Reach beta readiness by matching ZenTerm's page workflows on Linux. The first web panes start during Phase 2.5, in the order given there. The rest of this phase comes after it.

- `webkit6-rs` implementation of `PageKit` behavior: typed addresses through `zenterm-core`'s `pages`, served local folders over `zen-server`, remote loopback SSH forwards, isolated website data stores per machine and agent, `window.zen.send` bridge, Markdown and Mermaid rendering, theme CSS variable injection, downloads, context menus, and engine-tagged session history.
- `ZEN-1655` gaps the Linux app keeps for now: it refuses `page.eval --animate`, and it refuses `page.read`, `page.eval` and `page.wait` on a page it has not shown yet. It embeds the Markdown renderer and Mermaid in its binary, since it ships no resource folder.
- Desktop adapters: Keep Awake via `systemd-inhibit` or D-Bus idle inhibit, `xdg-open` and file-manager reveal for `ProgramLinkPolicy`, Wayland and X11 clipboard and primary selection, and pane snapshots.

### Phase 4: Packaging, server ownership, and release parity

- **One server install contract on Linux.** Reuse `zen-server`'s existing `host_app.rs` `app_managed` contract (**verified** in `vendor/zen-server/crates/herdr-core/src/host_app.rs`): Linux `.deb`/AUR packages install `zenterm-server` in `/usr/bin` (or `/usr/lib/zen-term/`) and tarballs install under `~/.local/share/zen-term/`, never `~/.local/bin/`. Extend `serves_from_app()` to recognize those Linux app-managed paths so Mac `Add Machine` and `Update` return `app_managed` instead of shadowing or restarting a Linux desktop's running server. Linux desktop installers clear or warn on any stale `~/.local/bin/zenterm-server`.
- **Distribution channels.** Ship `x86_64` and `aarch64` tarballs built against an older glibc baseline (Debian 12 or Ubuntu 22.04) with a signed EdDSA updater, plus `.deb` and AUR packages with self-update disabled. Skip Flatpak initially because sandboxing conflicts with host shells, SSH agents, and developer tools.
- **Media packages are required.** WebKitGTK's web process aborts on a page that plays media when GStreamer has no `autoaudiosink`, and Arch lists `gst-plugins-good` as an optional dependency of `webkitgtk-6.0` (**verified** on `omakase-desk`). Without `gst-libav`, github.com's HEVC hero video stays blank, and `gst-plugins-bad` changes nothing there (**measured** on `omakase-desk`, 31 December 2026). The `.deb` and AUR packages list WebKitGTK, `gst-plugins-good` and `gst-libav` as required (`gstreamer1.0-plugins-good` and `gstreamer1.0-libav` on Debian and Ubuntu), so nobody installs them by hand. Until then the app names the ones a machine doesn't have, on a crashed page and in `bin/install-linux-dev`.
- **The app starts without WebKitGTK.** `zenterm-linux` links `libwebkitgtk-6.0` directly, so a machine without it cannot start the app at all (**verified** by `ldd`). A tarball cannot install system packages. Load WebKitGTK when the first page opens, so terminals work on any machine, and have the page name the missing packages and the command that installs them.
- **Third-party notices ship with the Linux app.** The binary embeds markdown-it, Prism and Mermaid from `cli/Sources/AgentSetup/Pages/markdown`, and libghostty beside it, and no Linux build shows or installs their notices yet (**verified** on this branch). Each package installs `THIRD-PARTY-NOTICES.md` and the app shows it.
- **Public rollout.** Daily builds first, then public beta once web panes pass, then stable once parity has no unexplained gaps.

### Phase 5: Retire Swift `zen` on Linux (optional)

Once `ControlProtocol`, `ServerKit`, `LayoutKit`, `WorktreeKit`, and `AgentSetup` live in `zenterm-core`, port the `zen` CLI (6,676 lines of Swift on `39a02e703`, **measured**) into the same Rust workspace. That retires the static Linux Swift SDK toolchain and Docker verification step in `bin/linux-zen` ([releasing.md](../../../docs/releasing.md), **verified**).

## Keeping both apps in step

Parity means the same user result, the same saved layout state, and the same `zen` control-socket answer. Shortcuts and native desktop presentation may differ.

1. Shared behavior and its tests land in `zenterm-core` in one pull request alongside the macOS view change. Phase 2 has a temporary exception, described in Phase 2.5.
2. Required CI checks compile both macOS and Linux, run `zenterm-core` tests on Linux, and run the same `zen` control-socket integration suite against both apps.
3. The Linux view follows within 14 days, with at most 10 open parity items. Both numbers are judgment.
4. A shared command parity registry lives in `zenterm-core`. Every command marks its Linux state as shipped, pending, or never with a reason. A command with no entry fails compilation. No minor release ships while either limit is exceeded. The release before the [house move](../house-move.md) is the one exception, because new Mac features are paused until 10 or fewer commands are pending.

## Risks

- **Two installers, one server.** A Linux desktop package and a Mac's SSH `Add Machine` install can write `zenterm-server` to different paths and trigger unexpected restarts unless they share one ownership rule (**verified** in [research.md](research.md)).
- **Ghostty Linux patch drift.** Ghostty's maintainers declined a Linux embedding platform in March 2026, so every Ghostty pin bump may require rebasing the Linux patch (**verified**). If upkeep grows too high, switch the Linux terminal widget to `libghostty-vt` inside `GtkGLArea`.
- **FFI friction on macOS.** Calling `zenterm-core` from Swift adds a UniFFI or C ABI boundary. Keep calls coarse-grained (commands in, state snapshots out) so the boundary stays thin and debuggable (**inferred**).
- **Hidden tabs and drawers in GTK 4.** Unmounted or hidden GTK widgets may drop GL or WebKitGTK state if detached carelessly (**inferred**). Verify in Phase 0.
- **NVIDIA and WebKitGTK.** Linux users on NVIDIA drivers report blank WebKitGTK views under some DMA-buf paths (**verified** in [research.md](research.md)). Test on NVIDIA hardware before beta.
- **Shortcuts.** `Super` belongs to the compositor, and Ctrl with a letter or Alt with a letter reaches terminal programs, so macOS `Cmd` chords need deliberate Linux defaults (**verified**). `KeyChord::collides_with_terminal` holds that rule for the defaults.

## Open decisions

- Which non-Hyprland Linux desktop environments (such as GNOME or KDE) are tested at beta, and sourcing an NVIDIA machine before beta.
- Whether to also verify `WebKitGTK` on `omakase-xps` (Intel Arc B390) before Phase 3 begins.
