# zen and its libraries

`zen` controls ZenTerm from a shell. It is written in Swift, and `Package.swift` at the root builds it. The Mac app uses the same libraries.

## Run it and see a change

```sh
swift build --jobs 4 --product zen
.build/debug/zen list --pretty
swift test --jobs 4 --filter zenTests
```

- **A command goes to the ZenTerm you're in.** To try one safely, start a build with `bin/run` and run `zen` from a pane of it. `--socket` picks another app.
- `bin/linux-zen compile` builds it for Linux. It needs the swift.org toolchain, and it is the only check that the Linux half still compiles.

## What goes where

| Target | Holds |
| --- | --- |
| `zen` | the commands and what they print |
| `ControlProtocol` | the messages between `zen` and the app |
| `ServerKit` | talking to ZenTerm Server and to other machines |
| `LayoutKit` | the saved layout |
| `WorktreeKit` | git worktrees |
| `AgentSetup` | the guides, page templates and hooks that `zen` installs for agents |
| `AppLog`, `Digests` | logging, and hashes on both systems |

**All of it runs on Linux too.** It can't import AppKit, and an Apple-only import needs `#if canImport`. `Digests` stands in for CryptoKit, and `Mutex` for `OSAllocatedUnfairLock`.

**A rule goes in `core/`.** These libraries call it through `ZenTermCore`.

## What scripts depend on

People and agents run `zen` from scripts, so treat these as a contract:

- **Exit codes, JSON fields and the names of commands and options.** Add to them. Don't rename one or give it a new meaning.
- **The messages in [the control protocol](../docs/control-protocol.md).** The change that alters one updates that page. Both apps answer them.
- **Errors go to standard error,** so standard output is always the answer.

A new command needs its Linux half, or a line in the Linux app's [pending commands](../apps/linux/docs/pending-commands.md).

## Traps

- **An installed `zen` can be older or newer than the app.** An unknown field is ignored, and a newer protocol is refused.
- **The guides are for agents that have never seen ZenTerm.** Change `AgentSetup/Shared` when a command changes, or agents keep using the old one.
- **Run a program through `Subprocess`.** It empties both pipes and takes a timeout.

## More

- [Worktrees and commands on another machine](docs/worktrees.md)
- [Files in `~/.zenterm`](../core/docs/storage.md)
