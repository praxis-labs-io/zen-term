# Linux Ghostty embedding spike

**Decision:** Can a small GTK 4 host embed the pinned Ghostty surface on Linux and use it as a viewer of an existing ZenTerm Server terminal? This spike does not decide whether to build a Linux app. [Linux client research](../research/linux-client.md) sets out the broader decision.

## Baseline

On omakase-xps, stock Ghostty attached through the local ZenTerm Server to `air/t1055` in the Mac dev app. Drew typed into the live Claude session on Linux and saw the input on both machines. This proves the server path with the stock terminal, not the embedding path. Do not use that session as the spike fixture.

First target: x86_64 Omarchy, Hyprland on Wayland, Intel Arc B390 (`xe`), GTK 4.24, laptop panel at 2×. Use Ghostty pin `83fb95624b0439ee660c2679b43b38c8b63769cd`, the repo's carried patches, and Zig 0.17.0. Build in isolation from the macOS build and record the commands and dependency versions. Do not change the repository pin or the desktop configuration to make the spike work.

## 1. Draw an embedded frame

Build a small GTK 4 host in C or Zig with one window and one embedded Ghostty surface. Use Ghostty's embedding library and renderer, not the stock GTK app, a child terminal emulator, or a new renderer. Keep Linux-specific platform and graphics work in a separate patch against the pin. Feed a fixed fixture through `ghostty_surface_external_output`; do not start a shell or connect to a server for this check.

**Done when:** The fixture appears in the embedded surface at 2×, one window resize redraws it, and closing the window exits the host. Record the active GL renderer so software rendering cannot count as an Intel GPU pass. Record whether frames reach the host as DMABUFs or as CPU buffers: the renderer falls back to a CPU copy with only a warning, so the GL renderer string does not show it. Frames presented from CPU buffers make this checkpoint a pass with limits. Capture a frame and record the patch and build commands. If no frame is possible, isolate the first blocking platform or rendering boundary and stop before adding server transport.

## 2. Attach to one live terminal

Target a disposable terminal on the Mac dev app through the existing Linux `dev-app` server connection. The harness takes an explicit terminal address and uses the existing framed attach transport. Feed replay and live output to the same external surface used in step 1. Forward Ghostty's encoded input through the attachment. Follow the existing client contract for grid size, size ownership and automatic terminal replies; do not invent a second policy. Keep socket I/O off the GTK thread. Do not use a local PTY or run `zenterm-server attach` inside the surface to stand in for the transport.

**Done when:**

- The Linux window shows text printed in the scratch terminal before it attached, and live output follows without polling.
- With the Mac app viewing the same terminal, type a unique marker in the Linux window. The command runs once, and both viewers show its output. The server still has one terminal for the fixture.
- With both views open, exercise one terminal query and verify one reply. Record which viewer owns size and confirm a Linux resize follows that ownership.
- Close the Linux window, leave the Mac view and shell alive, then reopen the harness on the same address and see the marker in the restored screen.

## Closeout

Report **pass**, **blocked**, or **pass with limits** for each checkpoint. Hand over the reproduction commands, renderer evidence, exact patch delta, any unmet checks, and a recommendation to continue or stop. A pass warrants a separate decision about the broader research plan. It is not a commitment to ship.

Out of scope: Swift and GTK event-loop integration, WebKitGTK, layout and parity, automatic reconnect, input methods, 1.5× scaling, NVIDIA, Debian packaging, and a second Ghostty pin. Those remain untested even if this spike passes.
