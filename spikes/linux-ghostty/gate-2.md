# Linux Ghostty spike closeout

Both runs used the Linux GTK host on native x86_64 Wayland and ZenTerm Dev.app 2.1.0+1 on macOS. Each run used one new, parentless `--rm` terminal on the Mac that ran `scratch-query.sh` and then exec'd Bash. The name, address and PID matched before each operation. The Mac pane used the Mac-local form of that same address, not a new terminal. This report omits host names, instance IDs and fixture identifiers. `N` below is the per-run nonce.

## Result

**Gate 1: pass with limits.** The headless probe and the GTK 2× fixture smoke passed. The real Wayland window went from 400×240 to 560×300 logical pixels and painted 800×480 then 1120×600 device-pixel nodes of the fixture. It exited through the normal close path. Both fixture and shared runs reported `Mesa Intel(R) Arc(tm) B390 (PTL)`, vendor `Intel`, OpenGL 4.6 Core Profile Mesa 26.3.1-arch1.3. Ghostty rendered on the GPU and read premultiplied RGBA8 pixels back to CPU memory for GTK. The spike has no DMA-BUF path and makes no throughput or zero-copy claim.

**Gate 2: pass with limits.** The replay, keyboard and query path, size handoff and detach checks passed with real app views. The first run exercised both owners; the second reran replay, Linux-owner resize, the query, shell marker and detach/reopen with the stricter capture checks. Ownership handling did not change between runs. Linux input used press/release pairs through the GTK key encoder on this window's embedded surface. It did not exercise physical Linux keystrokes, GDK key event dispatch or an input method. One physical Mac Backspace in the empty scratch input line exercised that viewer's typing path.

| Check | Observation |
| --- | --- |
| Same terminal, visible replay | `pane.place` without focus adopted the disposable address in its own tab. The hidden tab refused `pane.snapshot`. With the scratch tab selected in the key dev-app window, `pane.snapshot` returned `capture: window`, 2904×1792 at 2×. That capture and a 1264×766 GTK terminal capture both contained `REPLAY-N` while both views were open. |
| Mac ownership and non-owner resize | In the first run, Linux first owned 66×18 as the last shown viewer. The Mac Backspace took ownership at 168×45. Resizing the GTK window changed its fit to 79×22 but did not change the 168×45 terminal grid, confirmed by the ordered GTK events and a scoped server `get`. |
| Linux ownership and owner resize | In the first run, Linux `a` and Return took ownership at its current 79×22 fit. After the typing and live paint, another GTK resize changed its fit and the terminal grid to 92×26, confirmed by the events and `get`. In the second run, Linux retained ownership; the first resize moved the terminal grid to 79×22 and the second to 92×26. |
| One reply, live output | With both views open, the program issued one Kitty graphics capability query. GTK queued one 12-byte automatic reply. The program received the exact `ESC _ G i=31;OK ESC \\` reply and no extra byte in its one-second check, then printed green `LIVE-N`. Both viewers showed it. The server read was used to check fixture state, not as evidence of what the Mac drew. |
| Unique Linux keyboard marker | The GTK smoke typed an `echo` command into the verified interactive Bash. The second run typed `echo key-''N` so the echoed command cannot match `key-N`. Both its 1758×1102 capture and the cropped Mac app capture contained exactly one standalone `key-N` output line. A scoped scratch screen read found one as well. |
| Detach and reopen | GTK reported `detached` and exited. The active Mac pane still showed `LIVE-N` and `key-N`; the terminal returned to the Mac's 168×45 grid with the same PID and interactive Bash. In the second run, two no-input GTK reopens on the same address found full `LIVE-N` and `key-N` lines in replay, with the green marker painted. A new PNG of the reopened GTK window showed exactly one `key-N` line. The prior Mac tab selection was restored by ID while each scratch was still selected. An `exit` sent only to each verified Bash removed its scratch (`get` returned `not_found`). No settings were changed. |

## Reproduce the shared run

Build using the [pinned build commands](README.md#reproduce). Use the [disposable terminal creation](README.md#live-attachment-on-a-disposable-terminal) through the `pid` check, with a fresh `zen1428-$nonce` name and the same `scratch-query.sh`. Export `HC_SESSION=dev-app`. The following guard must succeed before each attach, console action, capture or cleanup; it targets only the recorded terminal and does not list other sessions:

```bash
verify() {
    "$server" get "$address" --json | jq -e --arg name "$name" --arg address "$address" --argjson pid "$pid" \
        'select(.name == $name and .address == $address and .pid == $pid and .state == "live")'
}
verify | jq '{cols,rows,pid,state,shell:.foreground.shell}'
```

On the Mac, send newline-delimited control requests to the authorized `control.dev-app.sock` only. Set `pane` to `${address#*/}` (the verified Mac-local address) and use a private scratch PNG path. The operations used were `pane.place` with `{"pane":"<local-address>","focus":false}`, `view` with `{"pane":"<local-address>"}`, and `pane.snapshot` with `{"pane":"<local-address>","path":"<absolute-scratch-png>"}`. The tab needs to be visible; do not raise an inactive app or unlock the screen through automation. Only request and copy captures of the verified scratch. `pane.snapshot` must report `capture: window` for the same address and pane. See the [control socket format](../../docs/control-protocol.md#requests).

Start the GTK host with the private FIFO as its stdin. The FIFO lets the operator sequence the Mac observations with small actions inside this GTK process; it does not reach global input or take commands for other windows.

```bash
verify >/dev/null
work=$(mktemp -d)
mkfifo -m 600 "$work/actions"
GDK_BACKEND=wayland GHOSTTY_LOG=stderr stdbuf -oL "$window" \
    --shared-smoke "$server" "$address" "$nonce" "$work/gtk.png" \
    <>"$work/actions" >"$work/gtk.log" 2>&1 &
host_pid=$!
step() {
    verify >/dev/null || return
    [[ $(readlink "/proc/$host_pid/exe") == "$(realpath "$window")" ]] || return 1
    grep -Fzxq -- "$address" "/proc/$host_pid/cmdline" || return 1
    grep -Fzxq -- "$nonce" "/proc/$host_pid/cmdline" || return 1
    printf %s "$1" > "$work/actions"
}
```

1. Wait for `Painted the replay marker in the GTK window`. Send `step p`, wait for `Captured the GTK terminal frame`, save that PNG, and take the scoped Mac capture. Check both images for the exact replay marker before typing.
2. With both views shown, press Backspace once in the verified Mac pane with its empty input line. Wait for the Mac owner and terminal grid event. Send `step r`; compare `Fitted grid` and the unchanged server `cols,rows` from `verify`. Send `step t` to type the query trigger and check the Linux owner, new terminal grid, automatic reply and live paint in `gtk.log`.
3. Send `step r` and confirm both grids move together. Check `verify | jq -e 'select(.foreground.shell == true)'`, then send `step m`. Send `step p` after output paints and take the new Mac capture while both viewers are open. Check the PNGs for `LIVE-N` and one standalone `key-N` line each; repeat `step p` if the captured frame predates the shell output. For this run, `tesseract <png> stdout --psm 6` and `grep -Fxc "key-$nonce"` after trimming line whitespace returned `1` for each captured live view.
4. Send `step q` and `wait "$host_pid"`. The smoke exits successfully only after the query and both capture steps have run and it has sent the shell marker. Check `detached`, confirm the same PID and shell using `verify` and take another Mac capture of that pane. Reopen against the same address with `--attach-smoke "$server" "$address" "LIVE-$nonce"`, then `--attach-smoke "$server" "$address" "key-$nonce" --capture "$work/reopen.png"`. Verify identity before both runs and check the `Embedded screen contains`, paint and detach lines. Neither reopen sends keys. Check `reopen.png` for exactly one standalone `key-N` output line; the echoed command is not evidence. Once the verified foreground is the interactive shell, use the README's `send "$address" exit` and confirm removal.

## Build, patch and limits

```sh
cmake -S spikes/linux-ghostty -B .build/linux-ghostty -DCMAKE_BUILD_TYPE=Release
cmake --build .build/linux-ghostty --parallel 4
ctest --test-dir .build/linux-ghostty -V
GDK_BACKEND=wayland GHOSTTY_LOG=stderr .build/linux-ghostty/linux_ghostty_window \
    --smoke .build/linux-ghostty/window-2x.png
bin/lint
```

The build reused pinned Zig and dependency caches in this worktree. Zig 0.17.0, GCC 16.2.1, CMake 4.5.1, GTK 4.24.2, GIO 2.90.2, JSON-GLib 1.10.8 and EGL 1.5 were used, on Linux 7.3.10-4-omarchy with Hyprland 0.57.2. All four CTest entries passed: keyboard sink, frame probe, attachment grid and framed transport (14 transport cases). Wayland fixture smoke passed. `bin/lint` stopped at BSD-style `mktemp -d -t zen-lint` on GNU `mktemp`. No macOS build or Swift suite was run.

The delta on top of `417933a5` adds the GTK smoke controls and frame capture in `window.c`, exact smoke marker lines in `window_attachment.c`, magenta replay ink in `scratch-query.sh`, and this report and its README link. `--shared-smoke` pauses the attachment smoke for observations and drives only its own resize and keyboard adapter. The Ghostty pin `83fb95624b0439ee660c2679b43b38c8b63769cd`, all carried patches, `linux-embedded-frame.patch`, the transport, the normal GTK attach path and the macOS app are unchanged. No dependency or production code was added.

**Recommendation: continue to a separate Linux-client decision, not a release commitment.** A shared shell works in both app views on this host with the CPU-buffer presentation limit. The spike does not establish physical Linux key dispatch or IME, performance, DMA-BUF, 1.5×, another GPU or Ghostty pin, reconnect, Swift/GTK integration, WebKitGTK, layout parity or packaging. No broader compatibility claim follows from this run.
