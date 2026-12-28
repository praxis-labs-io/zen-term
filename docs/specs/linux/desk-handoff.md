# `omakase-desk` Phase 0 handoff

Session handoff for continuing Linux Phase 0 validation on `omakase-desk`. Written on 28 December 2026 against `omakase-air` commit `39a02e703` and spike branch `origin/feature/zen-1428-gate-2-verify-one-shared-shell-from-linux` (`474505185`).

Each claim is **verified**, **measured**, **inferred**, or **unknown**.

## Where things stand

- **Chosen direction.** Keep Swift and AppKit on macOS, build the Linux desktop app natively in Rust with GTK 4 (`gtk4-rs`) and WebKitGTK (`webkit6-rs`), and move shared app state incrementally into a Rust core crate (`zenterm-core`) beside `zen-server`. See [plan.md](plan.md) and [research.md](research.md).
- **What is already proven.** `origin/feature/zen-1428-gate-2-verify-one-shared-shell-from-linux` (`474505185`, 21 December 2026) already passed Ghostty embedding Gates 1 and 2 with limits on `omakase-xps` (Intel Arc B390, Omarchy, Hyprland, 2x Wayland). Embedded Ghostty rendered and shared a live shell with macOS, but presented RGBA8 frames through CPU memory with no DMA-BUF path and drove the GTK key encoder programmatically without physical key dispatch or IME. See [ghostty-spike.md](ghostty-spike.md).
- **What this `omakase-desk` session needs to prove.** Close the remaining Linux Phase 0 gates on AMD hardware so we can make the go or stop decision for Phase 1 (`zenterm-core`). The Mac-side Phase 0 gate (linking an empty `zenterm-core` crate into `ZenTerm.app` via UniFFI or C ABI) stays on `omakase-air`.

## Verified `omakase-desk` environment (28 December 2026)

| Check | State on `omakase-desk` |
| --- | --- |
| OS and kernel | Omarchy Linux `7.3.8-4-omarchy` (**verified**) |
| GPU | AMD Cezanne Radeon Vega (`05:00.0`, **verified**) |
| ZenTerm server | `zenterm-server` `0.1.22` running on `dev-app`, connected to `omakase-air`, beside `zen` and `zen-tui` in `~/.local/bin` (**verified**) |
| Installed build tools | `git 2.56.1`, `cmake 4.5.1`, `gcc 16.2.1`, `clang 23.1.5`, `pkg-config 3.0.11`, `mise 2026.12.11`, `gh 2.106.0` (**verified**) |
| Installed GTK libs | `gtk4 4.24.2`, `gtk4-wayland 4.24.2`, `egl 1.5`, `gio-2.0 2.90.2`, `json-glib-1.0 1.10.8` (**verified**) |
| Missing on `omakase-desk` | No `zen-term` git checkout yet (`~/Dev` holds only `drucial-dots`), no `rustc` or `cargo` or `zig` on PATH, and no `webkitgtk-6.0` pkg-config package (**verified**) |

## Bootstrap on `omakase-desk`

1. **Before switching to `omakase-desk`:** Commit and push `docs/specs/linux/` from `omakase-air` so `origin/main` carries these docs.
2. **Clone and install toolchains on `omakase-desk`:**

```sh
gh repo clone praxis-labs-io/zen-term ~/Dev/zen-term
cd ~/Dev/zen-term
mise trust && mise install
```

`mise.toml` installs Rust `1.95.0` and Zig `0.17.0` (**verified**).

3. **Install `webkitgtk-6.0` before step 3 below** (confirm with `pkg-config --modversion webkitgtk-6.0`):

```sh
sudo pacman -S --needed webkitgtk-6.0
```

4. **Check out the existing spike in a worktree:**

```sh
git fetch origin
git worktree add ../zen-term-spike origin/feature/zen-1428-gate-2-verify-one-shared-shell-from-linux
```

## Phase 0 tasks on `omakase-desk`

Run these in order and stop to report if a gate blocks.

### 1. Reproduce `zen-1428` on AMD Radeon Vega

In the `zen-term-spike` worktree:

```sh
cmake -S spikes/linux-ghostty -B .build/linux-ghostty -DCMAKE_BUILD_TYPE=Release
cmake --build .build/linux-ghostty --parallel 4
ctest --test-dir .build/linux-ghostty -V
GDK_BACKEND=wayland GHOSTTY_LOG=stderr .build/linux-ghostty/linux_ghostty_window \
  --smoke .build/linux-ghostty/window-2x.png
```

**Done when:** All four CTest targets pass, the Wayland smoke paints and resizes on the AMD GPU (record the exact Mesa GL renderer string), and any difference from the `omakase-xps` Intel run is logged.

### 2. Close the Ghostty embedding limits

Evaluate whether patched `libghostty` stays our Linux terminal widget or whether we switch to the `libghostty-vt` `GtkGLArea` fallback in [plan.md](plan.md):

1. **DMA-BUF presentation.** Prototype exporting Ghostty's rendered frame to GTK 4 as a DMA-BUF (`GdkDmabufTextureBuilder`) instead of CPU RGBA8 readback. Record whether zero-copy frames present cleanly on AMD Wayland, or measure CPU-readback frame cost if DMA-BUF blocks.
2. **Physical input, IME, and fractional scaling.** Run the interactive GTK window (without `--smoke`), verify real GDK key dispatch, dead keys, and Wayland IME, and test at 1.5x scaling if a monitor or compositor scale supports it.
3. **Second Ghostty pin rebase.** Test rebasing `spikes/linux-ghostty/linux-embedded-frame.patch` (279 lines) onto a newer Ghostty commit in a throwaway checkout and record the rebase effort and conflicts.

### 3. Run the `gtk4-rs` + `webkit6-rs` host probe

Build a small throwaway Rust crate (outside production targets, in `spikes/`) that opens one native Wayland GTK 4 window with one terminal view beside one `WebKitGTK` (`webkit6-rs`) web pane.

**Done when:**

- Both panes render on the AMD GPU at native Wayland scale with no blank `WebKitGTK` view.
- A page loads from a served local folder or loopback URL, executes injected user scripts, and completes a round-trip `window.zen.send` message back to Rust.
- Two pages use separate persistent `WebKitNetworkSession` data directories (proving per-machine and per-agent isolation).
- Hiding and re-showing a tab or drawer (`GtkStack` or equivalent) preserves both the live terminal and the loaded web page without dropping GL or WebKit state.

### 4. Closeout back into `docs/specs/linux/`

Record **pass**, **pass with limits**, or **blocked** for each task, along with commands, package versions, AMD GL renderer string, DMA-BUF result, patch rebase effort, and a clear recommendation on `libghostty` versus `libghostty-vt` `GtkGLArea`.

## Recorded results (`omakase-desk`, 28 December 2026)

Spike code lives on local worktree branch `spike/linux-phase-0` (based on `474505185`) in `spikes/linux-ghostty/` and `spikes/linux-rust-host/`. Production `main` and `vendor/ghostty` remain untouched (**verified**).

### Environment and package versions

| Component | Version |
| --- | --- |
| Kernel and OS | Omarchy Linux `7.3.8-4-omarchy` (**verified**) |
| GPU and GL renderer | `GL vendor=AMD; renderer=AMD Radeon Graphics (radeonsi, renoir, ACO, DRM 3.64, 7.3.8-4-omarchy); version=4.6 (Core Profile) Mesa 26.3.1-arch1.3` (**verified**) |
| Toolchains | `rustc 1.95.0`, `cargo 1.95.0`, `zig 0.17.0`, `gcc 16.2.1`, `cmake 4.5.1` (**verified**) |
| GTK and WebKit | `gtk4 4.24.2`, `gtk4-wayland 4.24.2`, `webkitgtk-6.0 2.54.3`, `javascriptcoregtk-6.0 2.54.3`, `libsoup-3.0 3.8.1` (**verified**) |
| Rust crates | `gtk4 0.11.5`, `gdk4 0.11.5`, `webkit6 0.6.1`, `javascriptcore6 0.6.0` (**verified**) |

### Task verdicts

| Task | Verdict | Evidence |
| --- | --- | --- |
| 1. Reproduce `zen-1428` on AMD Radeon Vega | **Pass** | All 4 CTest suites passed in `0.31 s` with identical pixel counts to Intel Arc B390 (`2393` ink pixels at 2x, `539` at 1x, **measured**). Unmodified 2x Wayland smoke passed in headless `sway` (`400x240` to `560x300` logical, `800x480` to `1120x600` device pixels, `top ink=2393`, **measured**). Running on the live Hyprland output failed before fixing fractional scale because `HDMI-A-2` ran at `1.6x` with DPMS off and locked (**verified**). |
| 2.1 DMA-BUF zero-copy presentation | **Pass** | Upgraded `linux-embedded-frame.patch` to 315 lines, removing `Device.zig` and `OpenGL.zig` `allow_dmabuf` overrides and exposing `GHOSTTY_LINUX_FRAME_DMABUF`, `GHOSTTY_LINUX_FRAME_MEMORY`, and `ghostty_surface_report_presentation_health` (**verified**). Imported zero-copy frames via `GdkDmabufTextureBuilder` (`fourcc=0x34324241`, `modifier=0x00ffffffffffffff`, `planes=1`) across `1.00x`, `1.50x`, `1.60x`, and `2.00x` Wayland outputs with visual inspection of `window-1.5x.png` (**verified**). 60-frame benchmark at `1920x1080` measured `1.237 ms/frame` for DMA-BUF versus `3.736 ms/frame` for CPU RGBA8 readback (**measured**). |
| 2.2 Physical GDK input, dead keys, IME, and fractional scaling | **Pass with limits** | Real Wayland events via `wtype` through `GtkEventControllerKey` and `GtkIMMulticontext` into `libghostty` passed for ASCII, `Ctrl+C` (`0x03`), `Up` (`ESC [ A`), `Return` (`0x0d`), `dead_acute + e` (`é`, `c3 a9`), and `Multi_key + ' + e` (`é`, `c3 a9`) with live `preedit` and `commit` callbacks (**verified**). Two host rules surfaced: bind `gtk_im_context_set_client_widget` on `realize` without also calling `gtk_event_controller_key_set_im_context`, and remap functional `keyval` values to canonical XKB keycodes because `embedded.zig` bypasses `gtk_key.remapKey` (**verified**). **Limit:** tested via headless `sway`, `wtype`, and `gtk-im-context-simple`, not with a live physical keyboard on `fcitx5` or `ibus` under Hyprland. |
| 2.3 Second Ghostty pin rebase | **Pass** | Tested the 315-line DMA-BUF patch against upstream Ghostty `7141f98deb` (28 December 2026, two months newer than pinned `83fb95624b` from 27 October 2026). Every Zig hunk in `embedded.zig`, `SharedDeps.zig`, `Metal.zig`, and `OpenGL.zig` applied with zero conflicts; only `include/ghostty.h` hunk 2 needed context from ZenTerm's carried `ghostty-external-io.patch` (**verified**). |
| 3. `gtk4-rs` + `webkit6-rs` host probe | **Pass** | Built `spikes/linux-rust-host` (`gtk4 0.11.5`, `webkit6 0.6.1`, `libghostty.so`) and ran `--smoke` across `1x`, `1.5x`, and `2x` Wayland outputs (**verified**). Left pane presented zero-copy DMA-BUF Ghostty frames; right pane rendered two `WebKitGTK 2.54.3` views over a loopback HTTP server with injected `window.zen.send` round-trips, isolated persistent `NetworkSession` directories (both saw `prior=null`), and preserved live GL and JS state across `GtkStack` hide and reshow (**verified** and visually inspected in `rust-webkit-1.5x.png` and `rust-webkit-2x.png`). Also verified `gtk4-rs` + Ghostty DMA-BUF + `GtkStack` at `1x`, `1.5x`, and `2x` on Intel Arc B390 (`omakase-xps`, `fourcc=0x34324241`, `modifier=0x0`, `planes=1`, **verified**). **Limit:** NVIDIA and Intel `WebKitGTK` remain untested before beta. |
| Mac FFI gate (`omakase-air`) | **Pass** | Verified `uniffi 0.33` + Rust `1.95.0` static `.framework` (`zenterm_coreFFI.framework`) inside `ZenTermCoreFFI.xcframework` against Apple Swift `6.4` and Xcode `27.0` (**verified**). Generated Swift compiled with zero warnings under Swift 6 `.treatAllWarnings(as: .error)`, linked statically into `ZenTerm` (`10` `uniffi_zenterm_core` symbols, zero dynamic dependency; `1.04 s` incremental Rust release rebuild), passed `@Suite(.leakChecked)` tests (`0.010 s`), passed `bin/check-warnings` (`1769` files), and passed `bin/lint` (**measured** and **verified**). Static `.framework` packaging is required so headers do not enter `Products/Debug/include/` and collide with `GhosttyKit.xcframework`'s umbrella header (**verified**). |

### Recommendation: `libghostty` versus `libghostty-vt` `GtkGLArea`

**Keep patched `libghostty` as the Linux terminal widget.** DMA-BUF zero-copy export already exists in upstream Ghostty's `OpenGL` renderer, works at `1.237 ms/frame` at 1080p on AMD Wayland across `1x`, `1.5x`, `1.6x`, and `2x` scales, and imports into `gtk4-rs` through `gdk::DmabufTextureBuilder` with automatic CPU fallback (**verified** and **measured**). Removing the `allow_dmabuf` hack eliminated every upstream Zig conflict across two months of Ghostty commits, leaving less rebase friction than ZenTerm's existing macOS patches (**verified**). Keep `libghostty-vt` inside `GtkGLArea` only as a contingency if upstream removes `OpenGL` DMA-BUF export or breaks `apprt/embedded.zig` on Linux.

## Guardrails

- Do not touch or restart the installed `~/.local/bin/zenterm-server`, `zen`, or `zen-tui` binaries on `omakase-desk`.
- For any live server attach check, create a disposable `--rm` terminal on `HC_SESSION=dev-app`; never attach to an existing user terminal.
- Keep all spike code inside `spikes/` on a branch or worktree. Do not change `vendor/ghostty` or add production dependencies on `main`.
