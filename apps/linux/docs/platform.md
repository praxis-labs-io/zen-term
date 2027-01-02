# Platform notes

What the toolkits do that the code can't tell you.

## Why these toolkits

- **GTK 4 in Rust.** It has Wayland, input methods, screen readers and fractional scaling. Swift in GTK's event loop was tried. Its main-actor work never ran without private runtime hooks, and its timers never fired.
- **Not GPUI.** It can't draw a web page, and its web view forces the app off Wayland. It would also need a terminal renderer of our own on both systems. Look again only if Windows becomes a goal.
- **Not Tauri, Electron or Qt.** Each replaces a native Mac app that works.

## Ghostty

- **Ghostty has no Linux embedding of its own,** and its maintainers declined to add one. Ours is a change we carry, so an update to Ghostty may break it. If that costs too much, the other way is a widget that draws from `libghostty-vt`.
- **Frames go to GTK without a copy,** through DMA-BUF. When that fails Ghostty copies through the CPU with only a warning, and the name of the renderer doesn't show it.
- **GTK must draw with OpenGL.** Its Vulkan renderer copies each frame through the CPU. `gtk_renderer.rs` sets this before the first window.
- **A pane shown again waits for a fresh frame.** The last one drawn while it was hidden is stale.
- **The compositor stops drawing a window it doesn't show.** A spinner that keeps its own timer would run there forever, so all of them share one.

Tested on AMD and Intel graphics, at 1x, 1.5x, 1.6x and 2x. Not tested on NVIDIA.

## WebKitGTK

- **A page's back and forward history stays on the Mac.** The layout holds it in WebKit's own format for the Mac, which WebKitGTK can't read. Linux loads the saved address, and leaves the history as it was unless the address changes.
- **The app links it directly,** so a machine without it can't start the app.
- **A page that plays sound can crash its process** when GStreamer's `good` plugins are missing. Without `gst-libav` some video stays blank. `zenterm-linux --media-check` names what a machine lacks.
- **It can't take a picture of a page that was never shown.** So `page.read`, `page.eval` and `page.wait` are refused on one, and so is `page.eval --animate`.
- **The second page stays blank without a desktop portal.** With no `xdg-desktop-portal` on the session bus, WebKitGTK gives every page after the first a size of 0 by 0. A test that starts the app with a bare environment needs `dbus-run-session --` in front of it.
- **It paints white before a page's first drawing.** The pane's own color covers it until then.
- **An address pattern can't name a port.** One that matches `localhost` matches every port on it.
- **Back can bring a page that runs no script of ours,** so the theme is applied again.
- **The page scripts are in the app's binary,** since it ships no resource folder.

## Working with a Mac

- **A locked or sleeping screen still counts as showing its panes,** because only GTK's map and unmap are reported to the server. So a pane here can keep a terminal's size that a Mac would give up. [Terminals](../../macos/docs/terminals.md#two-screens-on-one-terminal) has the rule.
- **A Linux machine can have two servers installed:** the app's and the one a Mac puts there. The app's wins. A Mac that finds it says to update ZenTerm on that machine, and installs nothing. [`host_app.rs`](https://github.com/praxis-labs-io/zen-server/blob/main/crates/herdr-core/src/host_app.rs) in `zen-server` decides which is which, by folder.
