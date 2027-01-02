# ZenTerm

A terminal for people who run coding agents. This repo holds the Mac app, the Linux app, the iPhone app and the code they share.

## The parts

**Open a part's guide before you change that part.** It says how to run it, where its code goes and what will catch you.

| Part | What it is | Read first |
| --- | --- | --- |
| `apps/macos/` | the Mac app, in Swift | [its guide](apps/macos/AGENTS.md) |
| `apps/linux/` | the Linux app, in Rust | [its guide](apps/linux/AGENTS.md) |
| `apps/ios/`, `bridge/` | the iPhone app, and the program phones connect to | [the phone guide](apps/ios/AGENTS.md) |
| `cli/` | `zen`, and the Swift it shares with the Mac app | [its guide](cli/AGENTS.md) |
| `core/` | the rules both desktop apps share, in Rust | [its guide](core/AGENTS.md) |
| `vendor/zen-server/` | ZenTerm Server, which keeps terminals running | [its repo](https://github.com/praxis-labs-io/zen-server) |
| `vendor/ghostty/` | Ghostty, which draws the terminal | [its guide](https://github.com/praxis-labs-io/zen-ghostty/blob/main/ZENTERM.md) |
| `bin/` | every build, check and release script | the comment at the top of each |

**What depends on what:**

- The Mac app and `zen` use `cli/` and `core/`. The Linux app uses `core/`. `core/` uses none of them.
- Each desktop app talks to the server. The bridge talks to the server too, and a phone talks only to the bridge.
- A change to the server or Ghostty reaches an app when its commit in `vendor/` moves.

## Where new code goes

| If it | It goes in |
| --- | --- |
| decides something: an order, a name, a state, a refusal | `core/`, even if one app uses it today |
| must be true with no app open | the server |
| draws, takes input or uses a platform feature | that app |
| changes the terminal, and nothing else can do it | Ghostty |

Look in `core/` before you write a rule. It may be there.

## Rules every part shares

- **Never block the main thread.** A stalled one freezes the window.
- **Only `TerminalKit` and `zenterm-ghostty` use Ghostty. Only `PageKit` uses WebKit on the Mac.** Everything else asks through them.
- **Never write a color, font, size or duration into a view.** Take it from a theme role or a token. Read the [design system](core/docs/design-system.md) before any change to what people see.
- **Words people read follow the [copy rules](core/docs/copy.md):** the app, `docs/config/`, the README and release notes.
- **Comments are rare.** A file's purpose when its name doesn't say it, a contract on a public name, and a reason the code can't show. None inside a function, and no `TODO`.
- **A lint or check message says why it failed.** Fix the cause. Never add a baseline entry or weaken a check.
- **A new Mac command needs its Linux half,** or a plan in [pending commands](apps/linux/docs/pending-commands.md).

## Working here

- **Run `bin/lint` and the tests your change covers.** CI runs the rest. Never run `bin/check` or `bin/release` unless asked.
- **Pass `--jobs "${SWIFT_BUILD_JOBS:-4}"` to every Swift build.** Several agents build on one machine.
- **Stop a dev build by its exact path,** as the Mac guide shows. Never touch a ZenTerm a person is using.
- **Ship only when asked.** A finished change isn't a request to open a pull request or cut a release. The `ship-feature` and `release` skills do those.
- **A change to docs or a skill alone, or to one constant, goes straight to `main`.**
- **Before you touch a ticket, a pull request, CI or a design, read [how we work](planning/how-we-work.md).**

## The docs

**The change that makes a doc wrong fixes it,** in the same pull request. A doc says what is true now, with no history, measurements or rejected designs. The reason for a change goes in its commit, and a plan goes in `planning/`. When you add to a doc, reread it and cut what stopped being true. Never cut a true line to make room.

| Folder | Holds |
| --- | --- |
| the root | `README.md`, `SECURITY.md` and this file |
| `docs/` | what people who build against ZenTerm read. Guides for users are on the website |
| `docs/config/` | the reference config files. The website and the tests read them here |
| `docs/release-notes/` | one file per version. Never edit a shipped one |
| `docs/images/` | the README's screenshots |
| `apps/macos/docs/`, `apps/linux/docs/`, `cli/docs/`, `core/docs/` | how that part works, and its traps |
| `planning/` | [how we work](planning/how-we-work.md) |
| `planning/specs/` | one spec per piece of work, deleted when it ships |
| `planning/ideas/` | ideas with nothing scheduled: status, date, why each stopped and what would restart it |
| `planning/product/` | who ZenTerm is for, and how to describe it |
| `planning/research/`, `planning/evals/` | dated reports. Write a new one instead of editing an old one |

- **Nothing in `planning/` says what the app does today.** It is as public as the rest of the repo.
- **Link a new doc from the guide of its part,** or from here. Add a folder only for a kind of doc none of these holds.
- **One rule, one place.** If a check enforces it, its message explains it and no doc repeats it.
- **Moving a file in `docs/` breaks links outside this repo.**
- **No ticket numbers outside `planning/`.** People who read the docs can't open them.
- [Contributing](docs/CONTRIBUTING.md) is for people outside the project. Where the two disagree, this file wins, and one of them is a bug.
