# Linux Ghostty spike closeout

This run used the Linux GTK host on native x86_64 Wayland and ZenTerm Dev.app 2.1.0+1 on macOS. One new, parentless `--rm` terminal on the Mac ran `scratch-query.sh` and then exec'd Bash. The name, address and PID matched before each operation. The Mac pane used the Mac-local form of that same address, not a new terminal. This report omits host names, instance IDs and fixture identifiers. `N` below is the per-run nonce.

## Result

**Gate 1: pass with limits.** The headless probe and the GTK 2× fixture smoke passed. The real Wayland window went from 400×240 to 560×300 logical pixels and painted 800×480 then 1120×600 device-pixel nodes of the fixture. It exited through the normal close path. Both fixture and shared runs reported `Mesa Intel(R) Arc(tm) B390 (PTL)`, vendor `Intel`, OpenGL 4.6 Core Profile Mesa 26.3.1-arch1.3. Ghostty rendered on the GPU and read premultiplied RGBA8 pixels back to CPU memory for GTK. The spike has no DMA-BUF path and makes no throughput or zero-copy claim.

**Gate 2: pass with limits.** The replay, keyboard and query path, size handoff and detach checks passed with real app views. Linux input used press/release pairs through the GTK key encoder on this window's embedded surface. It did not exercise physical Linux keystrokes, GDK key event dispatch or an input method. One physical Mac Backspace in the empty scratch input line exercised that viewer's typing path.

| Check | Observation |
| --- | --- |
| Same terminal, visible replay | `pane.place` without focus adopted the disposable address in its own tab. The hidden tab refused `pane.snapshot`. With the scratch tab selected in the key dev-app window, `pane.snapshot` returned `capture: window`, 2904×1792 at 2×. That capture and a 1264×766 GTK terminal capture both contained `REPLAY-N` while both views were open. |
| Mac ownership and non-owner resize | Linux first owned 66×18 as the last shown viewer. The Mac Backspace took ownership at 168×45. Resizing the GTK window changed its fit to 79×22 but did not change the 168×45 terminal grid, confirmed by the ordered GTK events and a scoped server `get`. |
| Linux ownership and owner resize | Linux `a` and Return took ownership at its current 79×22 fit. After the typing and live paint, another GTK resize changed its fit and the terminal grid to 92×26, confirmed by the events and `get`. |
| One reply, live output | With both views open, the program issued one Kitty graphics capability query. GTK queued one 12-byte automatic reply. The program received the exact `ESC _ G i=31;OK ESC \\` reply and no extra byte in its one-second check, then printed green `LIVE-N`. Both viewers showed it. The server read was used to check fixture state, not as evidence of what the Mac drew. |
| Unique Linux keyboard marker | The GTK smoke typed `echo key-N` into the verified interactive Bash. Both its 1758×1102 capture and the cropped Mac app capture contained exactly one standalone `key-N` output line, not counting the echoed command. The scratch screen also contained that output line once. |
| Detach and reopen | GTK reported `detached` and exited. The active Mac pane still showed `LIVE-N` and `key-N`; the terminal returned to the Mac's 168×45 grid with the same PID and interactive Bash. Two no-input GTK reopens on that address found `LIVE-N` and `key-N`, respectively, in replay, with the green marker painted. The prior Mac tab selection was restored by ID while the scratch was still selected. An `exit` sent only to that verified Bash removed the scratch (`get` returned `not_found`). No settings were changed. |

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

1. Wait for `Embedded screen contains REPLAY-N`. Send `step p`, wait for `Captured the GTK terminal frame`, save that PNG, and take the scoped Mac capture. Check both images for the exact replay marker before typing.
2. With both views shown, press Backspace once in the verified Mac pane with its empty input line. Wait for the Mac owner and terminal grid event. Send `step r`; compare `Fitted grid` and the unchanged server `cols,rows` from `verify`. Send `step t` to type the query trigger and check the Linux owner, new terminal grid, automatic reply and live paint in `gtk.log`.
3. Send `step r` and confirm both grids move together. Check `verify | jq -e 'select(.foreground.shell == true)'`, then send `step m`. Send `step p` after output paints and take the new Mac capture while both viewers are open. Check the PNGs for `LIVE-N` and one standalone `key-N` line each. For this run, `tesseract <png> stdout --psm 6` and `grep -Fxc "key-$nonce"` after trimming line whitespace returned `1` for each captured live view.
4. Send `step q` and `wait "$host_pid"`. Check `detached`, confirm the same PID and shell using `verify` and take another Mac capture of that pane. Reopen against the same address with `--attach-smoke "$server" "$address" "LIVE-$nonce"`, then with `"key-$nonce"` as the sole marker. Verify identity before both runs and check the `Embedded screen contains`, paint and detach lines. Neither reopen sends keys. Once the verified foreground is the interactive shell, use the README's `send "$address" exit` and confirm removal.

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

The delta on top of `417933a5` is the GTK smoke-only control and frame capture in `window.c`, plus this report and its README link. `--shared-smoke` pauses the existing attachment smoke for observations and drives only its own resize and keyboard adapter. The Ghostty pin `83fb95624b0439ee660c2679b43b38c8b63769cd`, all carried patches, `linux-embedded-frame.patch`, the scratch fixture, the transport, the normal GTK attach path and the macOS app are unchanged. No dependency or production code was added.

**Recommendation: continue to a separate Linux-client decision, not a release commitment.** A shared shell works in both app views on this host with the CPU-buffer presentation limit. The spike does not establish physical Linux key dispatch or IME, performance, DMA-BUF, 1.5×, another GPU or Ghostty pin, reconnect, Swift/GTK integration, WebKitGTK, layout parity or packaging. No broader compatibility claim follows from this run.
