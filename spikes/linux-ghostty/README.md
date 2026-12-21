# Linux Ghostty embedding build probe

This is the build checkpoint for the [Linux embedding spike](../../specs/linux-ghostty-spike.md). It builds the full Ghostty embedding library, not `libghostty-vt` or the stock GTK app, then links a headless C probe with that library and GTK 4.

## Reproduce

Run from the repository root on native x86_64 Linux. Prerequisites: a C compiler, CMake 3.22 or newer with a build tool, GTK 4 development files discoverable by `pkg-config`, Git, Bash, curl, tar with xz support, and `sha256sum`. A cold build needs network access to GitHub, ziglang.org, and Ghostty's pinned dependency URLs. It needs no submodule initialization, mise setup, or display session.

```sh
cmake -S spikes/linux-ghostty -B .build/linux-ghostty -DCMAKE_BUILD_TYPE=Release
cmake --build .build/linux-ghostty --parallel 4
ctest --test-dir .build/linux-ghostty -V
```

The build checks that `HEAD:vendor/ghostty` matches the spike baseline (`83fb95624b0439ee660c2679b43b38c8b63769cd`), fetches that commit into the CMake build directory, and uses the production patch helper to apply and reverse the carried `patches/ghostty-*.patch` files there. It downloads the official Zig 0.17.0 x86_64 Linux archive, verifies its SHA-256, and keeps the compiler and both Zig caches in the build directory. It runs upstream's build with four jobs:

```sh
zig build -j4 --prefix "$prefix" \
  -Dapp-runtime=none -Demit-macos-app=false -Di18n=false -Doptimize=ReleaseFast
```

Here `prefix` is `.build/linux-ghostty/ghostty-prefix` (passed as an absolute path). Upstream installs `ghostty-internal.so` with ELF SONAME `libghostty.so`. The spike adds that name as a symlink in the prefix so the loader can find it through the probe's RUNPATH. No upstream spike patch or production build changes were needed.

## Observed result

- Host: x86_64 Omarchy, Linux 7.3.10-4-omarchy, glibc 2.44.
- Tools: Zig 0.17.0, CMake/CTest 4.5.1, GNU Make 4.4.1, GCC 16.2.1, pkgconf 3.0.11, GTK 4.24.2.
- CTest: 1 passed. The probe runs without `DISPLAY` or `WAYLAND_DISPLAY`:

  ```text
  GTK 4.24.2; Ghostty 1.4.0-HEAD+83fb956; external IO ABI linked (no surface)
  ```

- `ldd .build/linux-ghostty/linux_ghostty_probe` resolved `libghostty.so` from the spike prefix and `libgtk-4.so.1` from the system. `nm -D .build/linux-ghostty/linux_ghostty_probe` showed a reference to `ghostty_surface_external_output`.

**Build checkpoint: pass.** The probe constructs an unregistered `GtkApplication`, calls `ghostty_init`, and reads `ghostty_info` and the default `external_io` field from `ghostty_surface_config_new`. It requires the patched `ghostty_surface_external_output` export at link/load time and checks that the loader found it in the file built by the spike. It cannot call the export without a surface. Nothing creates a window, shell, or server connection.

**Embedded frame: not attempted.** The first boundary for that checkpoint is that the pinned embedded C ABI accepts macOS and iOS platform tags but has no Linux platform tag. This build establishes neither renderer integration nor GPU output. Repository `bin/lint` stops on this host at `mktemp -t zen-lint` (GNU `mktemp` requires template placeholders); the Swift/Xcode gate is also not available here.
