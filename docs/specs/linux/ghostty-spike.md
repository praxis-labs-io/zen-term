# Linux Ghostty embedding spike

**Status:** Both gates passed with limits on 21 December 2026 on branch `origin/feature/zen-1428-gate-2-verify-one-shared-shell-from-linux` (`474505185`, stacked `ZEN-1422` through `ZEN-1428`, unmerged into `main`).

**Decision:** Can a small GTK 4 host embed the pinned Ghostty surface on Linux and use it as a viewer of an existing ZenTerm Server terminal? This spike does not decide whether to build a Linux app. [plan.md](plan.md) and [research.md](research.md) set out the broader architecture and decision.

## Recorded results (`474505185`, 21 December 2026)

Tested on native x86_64 Wayland (Omarchy Linux 7.3.10-4, Hyprland 0.57.2, `Mesa Intel(R) Arc(tm) B390 (PTL)`, OpenGL 4.6 Core Profile, GTK 4.24.2, Zig 0.17.0, Ghostty pin `83fb95624b0439ee660c2679b43b38c8b63769cd`) against `ZenTerm Dev.app` 2.1.0+1 on macOS. The spike lives in `spikes/linux-ghostty/` on that branch (27 files, 3,838 lines, including a 279-line `linux-embedded-frame.patch`).

- **Gate 1 passed with limits.** The headless probe and 2x Wayland GTK fixture smoke passed. The window resized from 400x240 to 560x300 logical pixels (800x480 to 1120x600 device pixels) and exited cleanly. **Limit:** Ghostty rendered on the Intel GPU and read premultiplied RGBA8 pixels back into CPU memory for GTK. No DMA-BUF zero-copy path was built, so no throughput claim follows.
- **Gate 2 passed with limits.** Replay, live output shared with the Mac dev app, single Kitty graphics capability query reply (`ESC _ G i=31;OK ESC \`), size-ownership handoff in both directions, and detach/reopen all passed. Four CTest suites passed (keyboard sink, frame probe, attachment grid, and 14 framed-transport cases). **Limit:** Linux input drove the GTK key encoder programmatically rather than testing physical keystrokes, GDK key event dispatch, or IME.

## Remaining unproven work from this spike

Phase 0 follow-up on `omakase-desk` (28 December 2026, AMD Radeon Vega, `spike/linux-phase-0`) closed the AMD DMA-BUF, fractional scaling (`1x`, `1.5x`, `1.6x`, `2x`), headless GDK/IME, and two-month pin rebase (`7141f98deb`) checks. See [desk-handoff.md](desk-handoff.md) for the recorded measurements and commands.

Remaining checks before committing to full Linux rollout:

- Live physical keyboard and external IME daemon (`fcitx5` or `ibus`) check on a visible Hyprland session.
- NVIDIA GPU testing for both `libghostty` DMA-BUF import and `WebKitGTK` presentation.
- Re-running the DMA-BUF path on Intel Arc (`omakase-xps`).

## Baseline

On `omakase-xps`, stock Ghostty attached through the local ZenTerm Server to `air/t1055` in the Mac dev app. Drew typed into the live Claude session on Linux and saw the input on both machines. This proves the server path with the stock terminal, not the embedding path. Do not use that session as the spike fixture.

First target: x86_64 Omarchy, Hyprland on Wayland, Intel Arc B390 (`xe`), GTK 4.24, laptop panel at 2x. Use Ghostty pin `83fb95624b0439ee660c2679b43b38c8b63769cd`, the repo's carried patches, and Zig 0.17.0. Build in isolation from the macOS build and record the commands and dependency versions. Do not change the repository pin or the desktop configuration to make the spike work.

## 1. Draw an embedded frame

Build a small GTK 4 host in Rust (`gtk4-rs`), C, or Zig with one window and one embedded Ghostty surface. Use Ghostty's embedding library and renderer, not the stock GTK app, a child terminal emulator, or a new renderer. Keep Linux-specific platform and graphics work in a separate patch against the pin. Feed a fixed fixture through `ghostty_surface_external_output`; do not start a shell or connect to a server for this check.

**Done when:** The fixture appears in the embedded surface at 2x, one window resize redraws it, and closing the window exits the host. Record the active GL renderer so software rendering cannot count as an Intel GPU pass. Record whether frames reach the host as DMABUFs or as CPU buffers, because the renderer falls back to a CPU copy with only a warning and the GL renderer string does not show it. Frames presented from CPU buffers make this checkpoint a pass with limits. Capture a frame and record the patch and build commands. If no frame is possible, isolate the first blocking platform or rendering boundary and stop before adding server transport.

## 2. Attach to one live terminal

Target a disposable terminal on the Mac dev app through the existing Linux `dev-app` server connection. The test host takes an explicit terminal address and uses the existing framed attach transport. Feed replay and live output to the same external surface used in step 1. Forward Ghostty's encoded input through the attachment. Follow the existing client contract for grid size, size ownership, and automatic terminal replies; do not invent a second policy. Keep socket I/O off the GTK thread. Do not use a local PTY or run `zenterm-server attach` inside the surface to stand in for the transport.

**Done when:**

- The Linux window shows text printed in the scratch terminal before it attached, and live output follows without polling.
- With the Mac app viewing the same terminal, type a unique marker in the Linux window. The command runs once, and both viewers show its output. The server still has one terminal for the fixture.
- With both views open, exercise one terminal query and verify one reply. Record which viewer owns size and confirm a Linux resize follows that ownership.
- Close the Linux window, leave the Mac view and shell alive, then reopen the test host on the same address and see the marker in the restored screen.

## Original closeout criteria

Report **pass**, **blocked**, or **pass with limits** for each checkpoint. Hand over the reproduction commands, renderer evidence, exact patch delta, any unmet checks, and a recommendation to continue or stop. A pass warrants the rest of Phase 0 in [plan.md](plan.md), not a commitment to ship. If DMA-BUF presentation or patch upkeep proves too expensive, evaluate the `libghostty-vt` `GtkGLArea` fallback in [plan.md](plan.md).

Out of scope for the `zen-1428` run: DMA-BUF zero-copy presentation, physical GDK key dispatch and IME, `zenterm-core` FFI bridge, `webkit6-rs` web panes, layout and parity, automatic reconnect, 1.5x scaling, AMD and NVIDIA GPUs, Linux packaging, and a second Ghostty pin. Those remain untested after `474505185`.
