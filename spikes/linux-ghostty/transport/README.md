# Linux Ghostty spike: terminal attachment

`zen_attachment` is the C transport library for one viewer of an existing terminal. It uses the same generation 1 hello, framed `terminal.attach`, and attachment events as `Sources/ServerKit`. It runs the supplied local `zenterm-server` executable as `connect --session dev-app`, on a byte stream with no PTY. It does not use the interactive attach command, create a terminal, or reconnect. No GTK or Ghostty code is linked into the transport.

## Build and test

Requires Linux, a C11 compiler, CMake 3.22 or newer, `pkg-config`, and the GIO (`gio-2.0`) and JSON-GLib (`json-glib-1.0`) development files. Checked with GIO 2.90.2 and JSON-GLib 1.10.8. JSON-GLib handles the existing JSON-RPC messages and viewer metadata.

```sh
cmake -S spikes/linux-ghostty/transport -B /tmp/zen-attachment
cmake --build /tmp/zen-attachment --parallel 3
ctest --test-dir /tmp/zen-attachment --output-on-failure
```

The tests launch a synthetic child in place of `zenterm-server`; they do not reach a real server session. They cover wire bounds and buffer reuse, generation and attach refusal, channel binding, output consumption while the host context ticks, credit, viewer events, disconnect with and without unread credit, and ordered detach.

## Host API

- Include `attachment.h` and link `zen_attachment`. Pass a private `GMainContext` to `zt_attachment_start`; `NULL` and the default context are rejected. Publish the returned handle before starting a dedicated non-GTK thread to run a `GMainLoop` on that context. The loop delivers events in order, separate from both GTK and the transport's I/O worker. Pass an executable path, an explicit address such as `machine/t7`, and the current nonzero viewer grid. Set the initial shown state and optional `#rrggbb` colors, cell size in pixels, and palette. Options are copied or encoded during the call. A `NULL` result means no callback will run; check `GError`.
- `ZT_ATTACHMENT_BOUND` arrives before any stream event. Commands are not held before binding. Use the bound event to publish initial focus and any grid, shown, or display changes since start. Use `zt_attachment_resize` for the **viewer** grid, not as an acknowledgment of the terminal grid. The server chooses size ownership using the existing focus and shown rules. Apply `ZT_ATTACHMENT_SIZE` and `ZT_ATTACHMENT_SIZE_OWNER` in arrival order. The server uses this viewer's fit while it owns size and announces each resulting size before the paint. A machine, unknown machine, or nobody as owner means drawing the server's other or last grid without echoing it as the viewer fit. Marshal GTK updates to its context and wait off GTK for the announced grid before feeding subsequent output.
- On the delivery thread, call `ghostty_surface_external_output` for each `ZT_ATTACHMENT_OUTPUT` before returning from its handler. Event data is borrowed for the callback. Replay and live output share the same ordered byte stream, with no replay-finished marker. Credit follows the completed feed. The feed can wait for Ghostty's app mailbox to drain, so keep GTK ticking and never wait for the feed from the GTK thread.
- Route Ghostty's external `write` and `automatic` callbacks to `zt_attachment_write` and `zt_attachment_answer`, respectively. Both use the bound channel; automatic input is the server's distinct frame kind, not human activity. Use `zt_attachment_focus`, `zt_attachment_show`, and `zt_attachment_report` for viewer state. Commands may come from Ghostty threads; they perform no blocking link I/O. A `false` return means nothing was queued. The queue is limited to 1 MiB of framed bytes and 1,024 commands, including a write in progress. There is one delivery awaiting consumption at a time; a frame is limited to 16 MiB and the plain hello line to 64 KiB.
- Call `zt_attachment_detach` to stop browsing without ending the program. It stops accepting writes, flushes queued commands in order, sends an empty close on the bound channel, and half-closes the helper's input. Keep both contexts running through `ZT_ATTACHMENT_STOPPED`. This last callback runs on the delivery thread after the last feed and transport cleanup, including reaping the helper. It distinguishes local detach, link loss, a server-side close, and failures. Stop any concurrent users of the handle before returning from this callback: the transport frees it upon return. Keep `userdata` valid through that callback and marshal surface teardown to GTK after the last feed. Do not block GTK waiting for `ZT_ATTACHMENT_STOPPED` or join the delivery thread while a feed can still be in progress. The helper inherits stderr so its diagnostics do not enter terminal output.

The [GTK host](../README.md) links this transport. The transport tests do not use GTK or a live terminal.
