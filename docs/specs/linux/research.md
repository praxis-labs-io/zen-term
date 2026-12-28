# Linux client research

Consolidated research on bringing ZenTerm to Linux. Combines the 16 December 2026 findings (measured against `aa8037d8b`, moved from `docs/research/linux-client.md`) with the 28 December 2026 GPUI and Rust-core reassessment (measured against `39a02e703`).

Each claim is **verified**, **measured**, **inferred**, or **unknown**.

## Current recommendation (28 December 2026)

Keep Swift and AppKit on macOS, build the Linux client natively in Rust with GTK 4 (`gtk4-rs`) and WebKitGTK (`webkit6-rs`), and move shared application state incrementally into a Rust core crate (`zenterm-core`) beside `zen-server`.

This supersedes the 16 December 2026 recommendation to build the Linux app in Swift with GTK 4 over a shared Swift core. See [plan.md](plan.md) for the phased plan and gates.

## Options compared

| Option | Mac impact | Linux native feel | Web panes (`PageKit`) | Terminal engine | Verdict |
| --- | --- | --- | --- | --- | --- |
| **AppKit (Swift) + GTK 4 (`gtk4-rs`) + shared Rust `zenterm-core`** | Zero rewrite, zero freeze; thin UniFFI or C ABI bridge | Native Wayland, IME, Orca accessibility, fractional scaling | Native `WKWebView` on Mac, native `WebKitGTK` on Linux | `GhosttyKit` Metal on Mac; patched `libghostty` or `libghostty-vt` `GtkGLArea` on Linux | **Recommended** |
| **AppKit (Swift) + Swift GTK 4 + shared Swift core** (16 Dec 2026 proposal) | Zero rewrite, zero FFI | Native GTK 4, but built on private Swift runtime hooks for GLib and broken Foundation `Timer` | Native `WKWebView` + `WebKitGTK` | Same as above | **Superseded** due to fragile Swift/GLib event-loop seam and Linux Swift GUI ecosystem risk |
| **Full rewrite in GPUI (Rust)** | Full rewrite of 113,876 lines of Swift and 88,226 lines of tests (**measured** on `39a02e703`); unproven Mac performance parity | Vulkan required (`llvmpipe` blocked by default); lagging Wayland IME, shadows, and accessibility | **Blocker.** `gpui-webview` (Wry) forces XWayland on Linux and breaks z-order; CEF OSR adds 100+ MB and Chromium upkeep | Must build and maintain a custom renderer over `libghostty-vt` for all OSes | **Rejected** unless Windows becomes a hard requirement |
| **Tauri or Electron** | Throws away native AppKit app | Non-native web chrome | Native web DOM | Browser canvas or fragile native-view punching | **Rejected** (misses native experience goal) |
| **Qt 6** | Non-native on macOS, throws away AppKit | Mature Wayland, IME, and accessibility | QtWebEngine (bundles Chromium) | Custom widget over `libghostty` or `libghostty-vt` | **Rejected** (hurts Mac native feel, LGPL and Chromium weight) |
| **Thin clients over UI state in `zen-server`** | Couples stable daemon to UI churn | Couples stable daemon to UI churn | Unchanged | Unchanged | **Rejected** (keep `zen-server` focused on terminals, replay, forwards, and layout storage) |

## Why GPUI was rejected (28 December 2026, `39a02e703`)

GPUI is an Apache-2.0 standalone Rust framework rendering to Metal (macOS), Vulkan via `wgpu` (Linux Wayland and X11), and DirectX 11 (Windows) (**verified**). It would eliminate the dual-UI tax and unify macOS, Linux, Windows, `zen`, and `zen-server` in Rust. Four concrete constraints outweigh those gains when the target is a native macOS and Linux app:

1. **Web panes collide with GPUI on Linux Wayland.** Pages are core to ZenTerm (`Sources/PageKit` is 4,146 lines and relies on isolated `WKContentWorld` scripts, `WKScriptMessageHandlerWithReply`, per-machine and per-agent `WKWebsiteDataStore`s, `interactionState`, offscreen `takeSnapshot`, context menu editing, and download interception, **verified**). GPUI cannot render HTML. Using `gpui-webview` (Wry) relies on X11 window handles and GTK event-loop pumping on Linux, which forces XWayland and breaks GPUI overlay z-ordering (**verified**). Using CEF Offscreen Rendering preserves native Wayland and z-ordering, but adds 100+ MB to binaries, heavy per-pane RAM, Wayland DMA-buf plumbing, and ongoing Chromium security maintenance (**inferred**).
2. **You must build and own a terminal renderer on macOS too.** `libghostty-vt` 1.0 (November 2026, stable C ABI) provides VT parsing, grid state, reflow, and input encoding across macOS, Linux, and Windows, but zero rendering (**verified**). Replacing `GhosttyKit`'s dedicated Metal renderer on macOS with a custom GPUI renderer risks regressing throughput, ligatures, Kitty graphics, cursor shaders (`Sources/ZenTerm/Shaders`), and idle CPU (Zed's GPUI has a documented history of non-zero idle CPU ticks compared to event-driven AppKit, **verified**).
3. **GPUI is pre-1.0 and Zed-driven.** Breaking API changes happen frequently with no MSRV guarantee, and external PRs outside Zed's roadmap are deprioritized (**verified**). Herdr already carries a patched GPUI fork (**verified**).
4. **Rewrite scale and OS polish.** On `39a02e703`, ZenTerm holds 113,876 lines of Swift in `Sources/` (84,015 in `ZenTerm`, 370 files importing `AppKit`) and 88,226 lines in `Tests/`, plus 8 macOS framework integrations (`ScreenCaptureKit`, `UserNotifications`, `IOKit`, `Sparkle`, `Network`, `Carbon`, `CoreText`, `ImageIO`, **measured** and **verified**). Rewriting freezes or splits Mac development for quarters while taking on GPUI's maturing accessibility (AccessKit) and Wayland IME gaps.

If Windows becomes a primary requirement later, revisit GPUI with a throwaway spike testing one `libghostty-vt` pane beside one CEF OSR web pane on macOS and Wayland 2x before committing.

## Why shared Rust + `gtk4-rs` replaced shared Swift + Swift GTK 4

The 16 December 2026 report recommended Swift + GTK 4 over a shared Swift core so macOS needed no FFI and existing Swift packages could be reused directly. Two facts from that same report plus the current repository layout tilt the trade toward Rust:

1. **Swift inside GTK's event loop is fragile.** The 16 December 2026 probe measured that Swift `MainActor` work never runs inside GTK's GLib loop without a C bridge calling private Swift runtime functions, Foundation `Timer` never fires, and full app shutdown is untested (**measured** on `aa8037d8b`). Building a 25,000 to 40,000 line Linux desktop app on private runtime hooks creates ongoing compiler-upgrade risk (**inferred**).
2. **Rust is already half of ZenTerm's stack.** `vendor/zen-server` (`herdr-core` + `ghostty-vt`) is Rust (**verified**), and `gtk4-rs` + `webkit6-rs` are mature, first-class Linux desktop bindings with native GLib and async Rust integration (**verified**). Existing portable Swift packages total 11,166 lines (`PaneKit` 1,064, `TabKit` 70, `LayoutKit` 590, `ControlProtocol` 2,043, `ServerKit` 3,862, `WorktreeKit` 2,136, `AgentSetup` 1,093, `AppLog` 234, `Digests` 74, **measured** on `39a02e703`), which is small enough to port incrementally into `zenterm-core`.

## Measured findings carried forward (16 December 2026, `aa8037d8b`)

Three agents (Claude, Codex, and Antigravity) produced and cross-reviewed these findings against `aa8037d8b`:

| Part | Result |
| --- | --- |
| Swift in GTK's event loop | `MainActor` work never runs without a C bridge calling private Swift runtime functions (tested on Swift 6.4.3). Foundation `Timer` never fires. Full app shutdown is untested. **Measured** |
| `libghostty` on Linux | The pinned source builds with and without ZenTerm's patches, but cannot create a terminal because the embedding API accepts only Apple platforms. **Verified** |
| Drawing a Ghostty frame on Linux | On 21 December 2026 (`origin/feature/zen-1428-gate-2-verify-one-shared-shell-from-linux`, `474505185`), a 279-line Linux patch rendered embedded Ghostty on Intel OpenGL 4.6 at 2x Wayland and shared a live shell with macOS, reading RGBA8 pixels back through CPU memory. DMA-BUF zero-copy presentation, physical GDK input/IME, and rebasing onto a second Ghostty pin remain untested. **Verified** ([ghostty-spike.md](ghostty-spike.md)) |
| Ghostty Linux patch upkeep | Ghostty's maintainers declined a Linux embedding platform in March 2026, so ZenTerm would carry the patch. **Verified** |
| Web panes (`WebKitGTK`) | Most needed features passed a `WebKitGTK` probe with software drawing. A snapshot of a page that was never shown fails. **Measured** |
| Size of the Linux UI | 25,000 to 40,000 lines. **Inferred** from `agterm-linux`, which has 37,452 lines |
| Feature code written twice | About 91% with no shared core, 30 to 40% with a full shared core. **Inferred** from three days of pull requests |
| Mac chrome code movable without detangling | 5,775 of 60,395 lines on `aa8037d8b` (`ZenTerm` has since grown to 84,015 lines on `39a02e703`). **Measured** |

## Herdr desktop app observations (16 December 2026)

Herdr ships one Rust app on Linux, macOS, and Windows with GPUI and `libghostty-vt`, on the server core `zen-server` was forked from (Codex and Antigravity did not review this section of the original report):

- One feature reaches three desktops at once. The cost is a patched UI framework and no web views. **Verified**
- Open Linux reports cover input methods, window shadows, touch, and file paste, which GTK handles natively. **Inferred**
- Two Linux reports show the server's screen correct and the app's drawing wrong, demonstrating the maintenance cost of a custom terminal renderer. **Verified**
- Herdr's app may work with `zen-server` as it is, though nobody has run the two together. **Inferred**
