# Releasing the Linux app

Nobody can install ZenTerm for Linux yet. People build it from this repo. This is what a release needs.

**Not started.** The house move and the [core move](core-move.md) come first. Commands the app lacks are in [pending commands](../../apps/linux/docs/pending-commands.md).

## Packages

- **Ship a tarball, a `.deb` and an AUR package,** for `x86_64` and `aarch64`. Build against an older glibc, from Debian 12 or Ubuntu 22.04.
- **Only the tarball updates itself,** with a signed update. The other two turn that off.
- **No Flatpak at first.** Its sandbox gets in the way of the person's shell, SSH agent and tools.
- **The server goes in `/usr/bin`, `/usr/lib/zen-term/` or `~/.local/share/zen-term/`, never `~/.local/bin/`.** A Mac installs its own copy there. The installer warns about one it finds.
- **The `.deb` and AUR packages require WebKitGTK, `xdg-desktop-portal` and the media plugins.** On Debian and Ubuntu those are `gstreamer1.0-plugins-good` and `gstreamer1.0-libav`. On Arch they are `gst-plugins-good` and `gst-libav`, and Arch lists the first as optional. **Verified:** without it, a page that plays sound crashes.
- **Third-party notices ship with the app.** The binary holds markdown-it, Prism and Mermaid, with Ghostty beside it. No Linux build shows their notices yet.

## Before a beta

- **Start without WebKitGTK.** Today the app can't start on a machine that lacks it, and a tarball can't install it. Load it when the first page opens. Then the page names the missing packages.
- **Test on NVIDIA,** both the terminal and web pages. People report blank WebKitGTK views there.
- **Test web pages on Intel graphics.** Only the terminal was.
- **Test a real keyboard with an input method,** `fcitx5` or `ibus`.
- **Open links and show files through the desktop,** and take pictures of panes.

## Order

Daily builds, then a public beta once web pages pass, then stable once every missing feature has a reason.

## Staying level with the Mac

- A Linux view follows its Mac view within 14 days, with at most 10 commands pending. Both numbers are a judgment.
- No minor release ships while either is exceeded. The release before the house move was the one exception.

## Open

- Which desktops to test beside Hyprland, such as GNOME and KDE.
