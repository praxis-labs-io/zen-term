# Mac app

Swift and AppKit over Ghostty. `Package.swift` at the root builds it. There is no Xcode project.

## Run it and see a change

```sh
bin/build-ghosttykit && bin/build-zenterm-core && bin/build-zenterm-server   # once per machine
bin/run                                                                      # build and open it
swift test --jobs 4 --filter PaneTreeOpsTests                                # the suites your change covers
bin/lint
```

- `bin/run` stops and says what to rebuild when one of the three is out of date. [Contributing](../../docs/CONTRIBUTING.md) says what each makes and how a new worktree borrows them.
- **Pass `--jobs "${SWIFT_BUILD_JOBS:-4}"` to every Swift build.** Several agents build on one Mac.
- **Never run `bin/check`, `bin/release` or `bin/package-app` unless asked.** The first takes the whole machine, and the last replaces an app a person uses.
- **Stop a build by its exact path:** `pgrep -f '\.build/.*/ZenTerm$'`. A looser match kills test runs in other worktrees.
- The `drive-dev-app` skill drives a running build. It types real keys, so a person has to ask for it.
- The Component Gallery in a dev build shows every shared control.

## What goes where

| Target | Holds |
| --- | --- |
| `ZenTerm` | the window and everything drawn around a terminal |
| `TerminalKit` | terminals. The only target that may use Ghostty |
| `PageKit` | web pages. The only one that may use WebKit |
| `PaneKit`, `TabKit` | pane and tab layout, with no views |

`ZenTerm` reaches a terminal through `TerminalSurface` and a page through `PageSurface`. What only Ghostty can do stays inside `TerminalKit`.

**A new rule goes in `core/`, not here.** An order, a name, a state or a refusal is a rule.

## Traps

- **Never block the main thread.** No subprocess, folder walk or waiting read on it. Mark the function `@concurrent` to leave it.
- **Most tests can't see a dead shortcut.** A key crosses `KeyInterceptor` before any view. Try a new shortcut in a running app.
- **A config value read once goes stale.** The setting looks broken until a relaunch.
- **A keyboard layout call off the main thread ends the app with no crash report.** Loading the config makes one.
- **One main type per file,** a `struct` or a `final class` where you can. A type in `bin/oversized-types.txt` can't grow, so move code out of it first.
- **Fix a new lint violation,** or disable the rule at that line with a one-line reason. The rules about tests can't be disabled. After you move a file, run `bin/lint --move <old> <new>`.
- **Doc comments go on `public` names in the library targets,** never in `ZenTerm` or tests.

## More

Read the one for the area you're changing.

- [Terminals](docs/terminals.md), and the [Ghostty guide](https://github.com/praxis-labs-io/zen-ghostty/blob/main/ZENTERM.md) for changing Ghostty itself
- [Panes, tabs, workspaces and windows](docs/layout.md)
- [Agent state](docs/agent-state.md)
- [Web pages](docs/pages.md)
- [Keys, settings and sockets](docs/keys-and-config.md)
- What Neovim plugins rely on: [moving between splits and panes](../../docs/nvim-navigator-protocol.md) and [the theme](../../docs/nvim-theme-protocol.md)
- [The server and the saved layout](docs/server.md)
- [Components](docs/components.md), after the [design system](../../core/docs/design-system.md)
- [Swift and AppKit traps](docs/swift-conventions.md): windows, events, layout, layers and motion
- [Testing](docs/testing.md): what to test, and the traps in testing AppKit
- [Releasing](docs/releasing.md) and [third-party notices](docs/third-party-notices.md)
