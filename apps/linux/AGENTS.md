# Linux app

Rust, GTK 4 and WebKitGTK. It draws, takes input and talks to the desktop. It decides nothing: every rule comes from `zenterm-core`.

## Run it and see a change

```sh
bin/build-linux-ghostty                                   # once, and again when it says so
cargo build --manifest-path apps/linux/Cargo.toml
apps/linux/target/debug/zenterm-linux --session my-test   # a server and socket of its own
```

- **It needs a `zenterm-server`,** beside the app or on `PATH`. `ZENTERM_SERVER` names another one. [`zen-server`](https://github.com/praxis-labs-io/zen-server) builds it.
- **Always name a `--session`.** Without one it can join the session a person is using.
- `--chrome-smoke out.png` draws the window with made-up content and saves a picture. It needs no server.
- `bin/linux-app-smoke` drives the built app with `zen` in a hidden desktop of its own. Run it after a change to panes, pages or a `zen` command.
- `cargo test --manifest-path apps/linux/Cargo.toml` runs on Linux only.
- `bin/install-linux-dev` replaces the ZenTerm Dev app a person uses. Don't run it unless asked.

## What goes where

| Crate | Holds |
| --- | --- |
| `zenterm-linux` | the app |
| `zenterm-ghostty` | the terminal widget, the only part that uses Ghostty |
| `zenterm-server-client` | the connection to ZenTerm Server |

**A rule never goes here.** An order, a name, a state or a refusal goes in `core/`. Where the Mac has the rule already, port it from the Mac's Swift, never from a copy here. `bin/check-rule-ownership` refuses a file here with no UI code, and one in `core/ownership.json` that grows.

**Where the two apps differ, this one follows the Mac.** Shortcuts, settings and how the desktop presents things are the exceptions.

## Traps

- **The GTK thread never waits.** Server calls and file reads run on another thread and come back. Feeding a terminal can wait on the GTK thread, so never feed from it.
- **A hidden pane stays alive in its stack.** Removing its widget from the window loses its drawing and its page.
- **WebKit reports a change inside the call that made it,** while the window may be borrowed. Handle it on the next turn.
- **Look up a GTK function newer than 4.14 by name at run time.** Linking it stops the app from starting on an older system.
- **Style only through the theme's CSS.** `design_lint.rs` is a test that refuses a literal color, size or duration, and says why.
- **Bundle every icon.** A system icon follows the desktop's theme. GTK also drops strokes, so icons are outlined when the app builds.
- **Paths follow XDG.** `xdg` in the core has them. `zen`, the server and the app must agree on the runtime folder.
- **No default shortcut uses Super, or a chord a terminal program needs.** Super belongs to the desktop. `KeyChord::collides_with_terminal` holds the second rule.

## More

- [Platform notes](docs/platform.md): GTK, Ghostty and WebKitGTK, and why the app uses them.
- [Pending commands](docs/pending-commands.md): what the Mac has and this app doesn't, and the plan for each.
- [Design system](../../core/docs/design-system.md): read it before any UI change.
- [Releasing it](../../planning/specs/linux-release.md): a plan. Nothing ships yet.
