# Contributing

How to set up the repo and send a change. The root [`AGENTS.md`](../AGENTS.md) says where everything is, and each part has a guide beside its code. They are written for coding agents, and they work as well for a person.

## Set up the Mac app

You need Xcode 26 or later. The Command Line Tools alone do not have the Metal compiler.

```sh
git clone https://github.com/praxis-labs-io/zen-term.git && cd zen-term
xcodebuild -downloadComponent MetalToolchain
bin/build-ghosttykit       # takes a few minutes
brew install mise
bin/build-zenterm-core
bin/build-zenterm-server
bin/run
```

| Script | Makes | In |
| --- | --- | --- |
| `bin/build-ghosttykit` | Ghostty as a library, and the files it reads at run time | `Frameworks/GhosttyKit.xcframework` and `apps/macos/Sources/TerminalKit/Resources/ghostty-resources` |
| `bin/build-zenterm-core` | the shared Rust rules and their Swift bindings | `Frameworks/ZenTermCoreFFI.xcframework` and `core/ZenTermCore/Sources/ZenTermCore/zenterm_core.swift` |
| `bin/build-zenterm-server` | ZenTerm Server for the Mac and for Linux. Run it after `bin/build-ghosttykit`, whose files it uses | `Server` |

- **Each checks out the submodules it needs.** `mise` keeps the pinned Rust and Zig in its own folder. Nothing installs globally.
- **You run one again only when its inputs change.** `bin/run` and `bin/check` stop and name the script.
- **Git ignores what they make, so a new worktree has none of it.** Link or copy those five paths from your main checkout, or build them again.
- **CI uses Xcode 27.0.** `swift format` ships with Xcode, so another version can format a file differently.
- There is no Xcode project. Open `Package.swift` for the debugger or Instruments.

For the other parts, follow the guide for [the Linux app](../apps/linux/AGENTS.md), [the iPhone app](../apps/ios/AGENTS.md) or [`zen`](../cli/AGENTS.md).

## Check it

```sh
bin/lint                                        # format, lint and the repo's own checks
swift test --jobs 4 --filter PaneTreeOpsTests   # the tests your change covers
bin/check                                       # everything CI runs for the Mac app
```

- `bin/check` needs Node.js 22 or later. It takes most of the machine, so keep it for the end.
- **A compiler warning fails CI.** So does a test that takes too long.
- **A lint message says why it failed.** Fix the line, or disable the rule there with a one-line reason.
- **Older violations are listed in `.swiftlint/baseline/`.** Changing a listed line means fixing it. Then run `bin/lint --prune <rule>`. After you move a file, run `bin/lint --move <old> <new>`. Nothing adds an entry.
- `bin/run` and `bin/check` turn on the repo's pre-commit hook, unless you set `core.hooksPath` yourself. It lints the Swift files you staged.
- [Testing](../apps/macos/docs/testing.md) says what to test on the Mac, and what to show a person instead.

## Report a problem

**Help → Report an Issue** in the app fills in your version and a system report. Or open an issue on this repo. Report a vulnerability in private, as [`SECURITY.md`](../SECURITY.md) says.

The maintainers plan in a private tracker. A `ZEN-` number in a commit points there, and you never need to see it.

## Send a change

- **One branch, one pull request, one subject.** Keep a refactor in its own commit.
- **Open it as a draft,** and mark it ready when you are done. CI runs on a pull request that is ready, and only the jobs your change needs. A skipped one counts as passed.
- **Write `Closes #123`** when it fixes an issue.
- **A test goes in the same commit as the behavior it checks.**
- **Fix any doc your change makes wrong,** in the same pull request. A change to a config key or a shortcut updates [`docs/config/config`](config/config). A change to a `zen` command or a socket reply updates [the control protocol](control-protocol.md).
- **Words people read follow the [copy rules](../core/docs/copy.md).**
- **Leave no `TODO`.** `bin/lint` refuses one. Fix it, or say in the pull request what you left and why.

Maintainers cut the releases. `bin/package-app` makes a build you can hand to somebody. It builds `zen` for Linux too, and stops with the command to install what that needs.
