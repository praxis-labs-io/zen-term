# Linux Ghostty embedding spike

The [Linux embedding spike](../../specs/linux-ghostty-spike.md) uses the pinned Ghostty embedding library for a headless frame probe, a Wayland GTK 4 window and a headless keyboard test. The window presents a fixed ANSI fixture by default. It can also attach to an explicit terminal through the local dev-app server. Neither mode starts a local shell.

## Reproduce

Run from the repository root on native x86_64 Linux. Prerequisites: a C compiler, CMake 3.22 or newer with a build tool, GTK 4, EGL, GIO (`gio-2.0`), and JSON-GLib (`json-glib-1.0`) development files discoverable by `pkg-config`, Git, Bash, curl, tar with xz support, and `sha256sum`. GIO and JSON-GLib are required by the [transport target](transport/README.md). Rendering requires EGL with the surfaceless platform and OpenGL 4.3 or newer. A cold build needs network access to GitHub, ziglang.org, and Ghostty's pinned dependency URLs. The build and headless test need no submodule initialization, mise setup, or display session.

```sh
cmake -S spikes/linux-ghostty -B .build/linux-ghostty -DCMAKE_BUILD_TYPE=Release
cmake --build .build/linux-ghostty --parallel 4
ctest --test-dir .build/linux-ghostty -V
```

The build checks that `HEAD:vendor/ghostty` matches `83fb95624b0439ee660c2679b43b38c8b63769cd`, fetches that commit into the CMake build directory, applies the carried `patches/ghostty-*.patch` files, then applies [the Linux frame patch](linux-embedded-frame.patch). The exit trap reverses them in order from last to first. The spike patch is not part of the production patch glob. The script verifies the SHA-256 of the official Zig 0.17.0 x86_64 Linux archive and keeps the compiler and both Zig caches in the build directory. It builds with four jobs:

```sh
zig build -j4 --prefix "$prefix" \
  -Dapp-runtime=none -Demit-macos-app=false -Di18n=false -Doptimize=ReleaseFast
```

Here `prefix` is the absolute path to `.build/linux-ghostty/ghostty-prefix`. Upstream installs `ghostty-internal.so` with ELF SONAME `libghostty.so`. The script adds that name as a symlink in the prefix. Both hosts check that the loader resolved Ghostty from the spike prefix.

### Wayland smoke at 2×

The build includes `linux_ghostty_window` if `pkg-config` finds `gtk4-wayland` 4.12 or newer. From a Wayland session on a 2× output, run:

```sh
GDK_BACKEND=wayland GHOSTTY_LOG=stderr .build/linux-ghostty/linux_ghostty_window \
  --smoke .build/linux-ghostty/window-2x.png
```

The host opens its own window and waits for GTK to paint the fixture. The smoke changes its fixed window size request from 400×240 to 560×300 logical pixels. It requires both the Wayland toplevel and the terminal allocation to change, then checks for the fixture at the top of the fresh 2× frame. It writes the same GTK render node used in the window to PNG. The capture contains only the terminal content, not the desktop, decorations or other windows. The smoke closes its window and exits; failure to paint or resize before the watchdog expires is an error. To inspect the window and resize it yourself, omit `--smoke` and the PNG path; close the window to exit.

### Keyboard recording sink

```sh
ctest --test-dir .build/linux-ghostty -V -R '^linux_ghostty_keyboard_sink$'
```

The headless test passes GDK key metadata through the same adapter as the window and records callbacks from the real Ghostty external backend. It checks one typed write per press for text, Enter, arrows and Ctrl+C, with no duplicate legacy writes on release. Up changes from `ESC [ A` to `ESC O A` in application cursor mode. A device-status query produces one automatic `ESC [ 0 n` reply and no typed write. Focus is a separate state callback, even with terminal focus reporting enabled. The sink owns copies of byte spans received from Ghostty's I/O thread.

The fixture window discards encoded bytes. The bound attachment forwards both kinds of bytes through their separate transport calls. The host does not implement an input method.

### Live attachment on a disposable terminal

Use a current local `zenterm-server` with a `dev-app` connection to `air`. Create a new terminal for each smoke, and check that the returned address belongs to that terminal before attaching. Do not target an existing session.

```bash
server="$HOME/.local/bin/zenterm-server"
nonce="$(date +%s)-$$"
name="zen1427-$nonce"
created=$(HC_SESSION=dev-app "$server" run --on air --no-parent --no-notify --bg --rm \
  --name "$name" --json -- /bin/bash -c "$(cat spikes/linux-ghostty/scratch-query.sh)" zen1427 "$nonce")
address=$(jq -er --arg name "$name" 'select(.name == $name and (.address | test("^air/t[1-9][0-9bcdfghjkmnpqrstvwxyz]*$"))) | .address' <<<"$created")
before=$(HC_SESSION=dev-app "$server" get "$address" --json)
pid=$(jq -er --arg name "$name" --arg address "$address" \
  'select(.address == $address and .name == $name and .state == "live") | .pid' <<<"$before")
HC_SESSION=dev-app "$server" read "$address" | grep -F "REPLAY-$nonce"
window=.build/linux-ghostty/linux_ghostty_window
GDK_BACKEND=wayland GHOSTTY_LOG=stderr "$window" --attach-smoke "$server" "$address" "REPLAY-$nonce" "LIVE-$nonce"
HC_SESSION=dev-app "$server" get "$address" --json | jq -e --arg address "$address" --argjson pid "$pid" \
  'select(.address == $address and .pid == $pid and .state == "live") | {address,pid,state,cols,rows}'
GDK_BACKEND=wayland GHOSTTY_LOG=stderr "$window" --attach-smoke "$server" "$address" "LIVE-$nonce"
HC_SESSION=dev-app "$server" get "$address" --json | jq -e --argjson pid "$pid" \
  'select(.pid == $pid and .foreground.shell == true) | .address'
HC_SESSION=dev-app "$server" send "$address" exit
```

Run the sequence with `set -euo pipefail`. If the initial `read` precedes the first scratch output, retry that check on the verified address before opening the window. The first smoke checks the embedded screen for the replay marker. It sends `a` and Return to its own surface through the GTK key encoder. The fixture checks for one query reply and no second input before printing its live marker, then becomes an interactive shell. The final marker is green. The smoke waits for the text in Ghostty's screen and for the green ink in a GTK paint, then closes through the normal detach path. The second smoke has no live marker argument and sends no keys. It checks that the green live marker survived as replay. Only exit the scratch terminal once its foreground is the interactive shell (`get` reports `foreground.shell`).

The [shared shell closeout](gate-2.md) records the run with the Mac dev app, including the `--shared-smoke` controls for the same fixture.

For interactive use, run `GDK_BACKEND=wayland "$window" --attach "$server" "$address"` with the verified disposable address. Standard output records the fitted grid, the server grid and the size owner separately. A visible viewer sends its own fit; the server selects the owner and orders each grid change before its paint. The host draws the last announced grid without stretching it, clipping the right and bottom if it exceeds the viewport. Closing detaches the viewer, not the terminal. Local Ghostty shortcuts are disabled in attachment mode so font zoom cannot change the parser's grid between server size announcements. Input before binding is not queued, and there is no reconnect.

## Frame contract

- `GHOSTTY_PLATFORM_LINUX` requires `external_io` and uses no platform payload. The Apple tags and C layouts are unchanged.
- Ghostty uses its existing surfaceless EGL/OpenGL context and memory-backed export path. The embedded host does not import or try to export DMA-BUF frames.
- `ghostty_surface_take_frame` takes the latest available frame on the host thread or returns `NULL`. Its opaque handle owns the pixel buffer until `ghostty_linux_frame_release`. Width and height are in device pixels. The format is premultiplied RGBA8, bottom row first, with `width * 4` bytes per row.
- The window host signals a nonblocking `eventfd` from Ghostty's wakeup callback. A GLib source drains it and calls `ghostty_app_tick` on the GTK thread. Ghostty's render action queues a GTK redraw; the widget takes the latest matching frame in its snapshot. GTK allocation and scale determine the device-pixel size sent to Ghostty. There is no host polling loop.
- A `GdkMemoryTexture` retains a `GBytes` whose finalizer releases the Ghostty frame. A GTK snapshot transform flips the image in logical coordinates without a CPU row copy. The renderer still reads pixels back to CPU memory, and GTK may upload them again to composite the window. This is not a zero-copy path or a performance result.
- The probe requires fixture-colored pixels at both expected dimensions and retains the first frame across the resize. It compares the rendered fixture width at 2× against a 1× control on the same surface, then releases all taken frames and destroys the surface and app. CTest logs the vendor, renderer and version from Ghostty's OpenGL context to identify whether the draw was hardware or software. Memory-backed export does not imply software rendering.

## Observed result

On x86_64 Omarchy (Linux 7.3.10-4-omarchy, glibc 2.44), CTest passed with Zig 0.17.0, CMake/CTest 4.5.1, GNU Make 4.4.1, GCC 16.2.1, pkgconf 3.0.11, EGL 1.5, and GTK 4.24.2:

```text
GL vendor=Intel; renderer=Mesa Intel(R) Arc(tm) B390 (PTL); version=4.6 (Core Profile) Mesa 26.3.1-arch1.3
2x frame 640x384; stride=2560; format=RGBA8 premultiplied, bottom row first; bytes=983040; fixture pixels=2393; fixture width=507
2x frame 960x480; stride=3840; format=RGBA8 premultiplied, bottom row first; bytes=1843200; fixture pixels=2393; fixture width=507
1x control frame 640x384; stride=2560; format=RGBA8 premultiplied, bottom row first; bytes=983040; fixture pixels=539; fixture width=266
```

The same probe passed with Mesa llvmpipe when run with `LIBGL_ALWAYS_SOFTWARE=1 LP_NUM_THREADS=4`. That run is a software control, not a GPU pass. Removing the fixture feed failed the pixel check. Forcing the initial scale to 1× failed the fixture width comparison.

On the same host, Hyprland 0.57.2 configured the smoke window at 400×240 and then at 560×300 logical pixels on the 2× Wayland output. GTK painted 800×480 and 1120×600 device-pixel frames with the fixture at the top. The resized window content was saved to `window-2x.png`, and the host exited after freeing the Ghostty surface and app. The GTK run reported the same Intel Arc B390 GL identity as the headless probe.

**Gate 1: pass with limits.** The headless probe and Wayland smoke pass. Presentation uses CPU readback, not DMA-BUF; other outputs and attachment are not covered. Repository `bin/lint` stops on this host at `mktemp -t zen-lint` (GNU `mktemp` requires template placeholders); the Swift/Xcode gate is not available here.
