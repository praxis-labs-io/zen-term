# Keys and config

How a key press reaches a command, how settings load, and how a change shows at once.

## The path of a key

`KeyInterceptor` sees every key before the responder chain. So a control's own `keyDown` test can pass while the key never reaches it in the app.

The order is: an open row menu, a shortcut being recorded, app shortcuts, then the mode (find, scroll), then the program.

- **A mode never takes ⌘ or ⌥ keys it has no use for.** Menu items such as Copy resolve after the interceptor.
- **`deferToTerminal` and `passThrough` differ.** The first means a shortcut matched and was handed to the program, so nothing else may touch it.
- **A command a text field owns is a menu item, never a shortcut.** Copy, Paste, Undo and Select All go to the focused field first. `TextEditingChords` lists the others.
- **macOS takes ⌘⌥D, ⌃⌘D, ⌘↑ and ⌘↓ first.** A shortcut bound there is dead while its tests pass.
- **A modifier release goes to every pane that is owed one,** not only the focused one.
- **`zen action` takes the same path as a key,** so it meets the same refusals.
- **A card is offered each shortcut first and swallows what it declines.** A shortcut that opens another card does nothing over a form.

Commands, default shortcuts and the parser are in `zenterm-core` (`commands`, `keymap`). `CommandCatalog` adds the Mac's title and symbol. A key press never calls the core, since the keymap is read into Swift once.

## Settings

The core parses the file and holds each default and range. `LoadedConfig` is what the app reads.

- **Nothing in a config file can crash the app.** A bad value falls back, is logged once and shows a warning on its Settings row.
- **`AppConfig.reload()` applies config, then theme, then posts `.configDidChange`.**
- **Gate an observer on what it reads, not on its name.** `.theme || .keymap` is the safe default. `ConfigApplierDifferentialTests` compares a gated change with an ungated one.
- **A view that keeps a setting goes stale.** Read it again at use, or rebuild on the change. `swift-conventions.md` has the traps.
- **Never treat a file you couldn't read as empty.** Every write goes through `ConfigFileIO`, which also follows symlinks. `ConfigWriter` keeps comments and unknown keys.
- **`= none` is a value.** It unbinds a shortcut, so the writer must not delete the line.
- **Nothing watches the file.** An edit by hand applies on reload.
- **The workspaces file loads off the main thread.** Build a card that shows it after the load.
- **A retired setting stays in the file.** An unknown key loads with no warning.

## Sockets

Both sockets sit on `SocketListener`. The path is named for the build, so a dev build never answers for the installed app, and a relaunch takes the path its shells already hold. A second copy of one build gets a path named for its pid.

- **Both sockets start before the first window.** A pane is told the path when it opens, and until a socket starts that is the usual one, which another copy of the app may hold.
- **A pane token is never reused across launches.** A shell with an old one gets its own pane or `not_found`, never someone else's.
- **Reply from the connection's thread,** so a client that stops reading never stalls the app.
- **A hangup is the write side's end.** A read end also arrives when a client only finishes sending.
