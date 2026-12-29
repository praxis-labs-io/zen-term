# ZenTerm

**One window for the terminals and agents on all your machines.**

ZenTerm is a native macOS terminal and multiplexer, built on libghostty.

[Website](https://zenterm.io) · [Install](#install) · [Docs](https://zenterm.io/docs) · [Releases](https://github.com/praxis-labs-io/zen-term/releases)

- **Every machine in one sidebar.** Add a Mac or a Linux machine over SSH, and its
  workspaces, panes and agents sit beside the ones on this Mac. Each pane runs on
  its own machine, in that machine's shell, folders and git.
- **Close the window and the work keeps running.** ZenTerm Server holds every pane in the
  background. Quit ZenTerm, lose the network or sleep this Mac, and programs on your other
  machines carry on. A machine that drops off reconnects on its own.
- **See which agent needs you.** The Agents list shows each agent in the window, on any machine,
  as waiting, done, working or idle. macOS notifies you when one stops for an answer.
- **Agents can drive it too.** With the `zen` CLI, an agent starts helpers, builds and dev
  servers in panes you can watch, on this Mac or another machine, and waits on them.

![The sidebar listing workspaces with their branch, a worktree nested under its workspace, a machine's workspaces under its header, and an Agents section with a helper and a command nested under the agent that started them](docs/images/sidebar.png)

## Work across machines

1. Choose **Add Machine** in the command palette or in Settings > Machines, and pick a host
   from your SSH config.
2. ZenTerm logs in, asks SSH's questions in the app, and offers to install ZenTerm Server
   there. The app carries the Linux builds, for x86_64 and ARM64, so that machine downloads
   nothing.
3. The machine gets its own section in the sidebar. Open a workspace there as you would on
   this Mac.

Panes, tabs, drawers and floats in that workspace all run on that machine. Paste a file or an
image into one of its panes, or drop a file on one, and ZenTerm sends it over first. Click a
web link there and it opens in a new tab on the Mac you clicked from.

Some Linux machines stop a user's programs at logout. Add Machine says when one does, and gives
the command that changes it.

`zen pane run --machine <name>` starts a command or a helper agent on another machine, and
`zen machine ls` lists the ones you added.

After a machine restarts, its panes come back in their tabs, each with a new shell in its last
folder. An agent that reported how to resume picks up its session. Other programs do not
start again.

## Install

Download `ZenTerm-<version>-arm64.dmg` from the
[releases page](https://github.com/praxis-labs-io/zen-term/releases), open it, and drag
**ZenTerm** onto **Applications**. The app is signed and notarized, so macOS opens
it without an "unidentified developer" warning.

Apple Silicon, macOS 15 or later. There is no Intel build.

On first launch, **Welcome to ZenTerm** shows how to work with panes, workspaces and
agents. Close it to resume on the next launch, or choose **Skip Setup** to go to your
session. **Help > Welcome to ZenTerm** replays the tour without changing your progress.

ZenTerm updates itself from then on. The [docs](https://zenterm.io/docs) walk
through the first hour.

The `zen` CLI ships inside the app and is on the `PATH` in every pane, so there is
nothing to install for it there. To run it from another terminal or a script, link
it in:

```sh
sudo mkdir -p /usr/local/bin
sudo ln -s /Applications/ZenTerm.app/Contents/MacOS/zen /usr/local/bin/zen
```

### Set up your agents

`zen setup claude`, `zen setup pi` and `zen setup agy` teach Claude Code, Pi and Antigravity
to start helpers and long-running commands in panes and wait on them. Antigravity support is
in beta. The last step of the tour lets you choose which agents to connect.
ZenTerm also offers setup when it sees one of these agents start in a pane, and
Settings > Agents installs or removes each one. `--keep-edits` skips an integration you edited, and `--remove` uninstalls it.

Start Antigravity with `zen agy` to let it run `zen` commands for that session without
prompting. Your own permission rules still apply.

For any other agent, ask it to run `zen guide harness` in a pane and follow it.

The [zen CLI Guide](https://zenterm.io/docs/cli) covers the rest.

## What it does

The terminal emulation is Ghostty's own, from
[libghostty](https://ghostty.org), built from a pinned `vendor/ghostty`
submodule. The layout, input routing, scroll mode, theming, and chrome are
ZenTerm's.

- **Machines.** Macs and Linux machines over SSH, each with its own section in the sidebar.
- **Pages in panes.** Open a site, a local dev server or an HTML file beside your terminals.
  An agent can open a page, read it and take a snapshot of it.
- **Panes that tile.** Split right or down, and move between panes by direction
  rather than by order.
- **Two drawers per tab.** One along the bottom, one down the right side, each
  running its own shell. Resize one from the keyboard or by dragging the gap beside it.
- **Tool floats.** Any command you name in the config becomes a card over your
  work on a chord you pick: lazygit, lazydocker, btop, a dev server. A float can
  stay warm between opens, or shut down when you dismiss it.
- **Workspaces.** A folder plus a layout, on any of your machines, so a project opens the way
  you left it.
- **A command palette over every action.** It lists actions by group with each
  one's current shortcut, filters as you type, and runs the selection on Enter.
  Rebind something and the palette shows the new chord.
- **Scroll mode and Find, in vim keys.** Move through the scrollback with
  `hjkl`, `w`/`b`/`e`, and `{`/`}`. `v` and `V` select, `y` copies.
- **One motion across Neovim splits and ZenTerm panes.** Bind `ctrl+hjkl` to the
  `nav_*` actions and install
  [zen-navigator.nvim](https://github.com/praxis-labs-io/zen-navigator.nvim):
  nvim walks its own splits and hands off to ZenTerm at the edge.
- **67 themes**, and a bring-your-own theme file. A theme colors the whole app,
  not the terminal text alone.
- **Neovim recolors with the terminal.** Install
  [zen-theme.nvim](https://github.com/praxis-labs-io/zen-theme.nvim) and switching
  theme in ZenTerm switches your editor's colorscheme to match, live.
- **A notification when an agent needs you.** With ZenTerm in the background and
  an agent stopped for input, macOS posts a banner and the tab gets a dot in the
  theme's red until you visit it.
- **Drive it from the command line.** `zen` opens workspaces, tabs and panes
  behind the one you're looking at, sends text to a pane and reads what it
  printed, and makes, opens and removes worktrees. An agent can start a helper
  agent, a build or a dev server in a pane of its own and wait on it, and you watch each
  one from the Agents list.
- **Keep Awake.** Hold the Mac awake until you turn it off, for a set time, or
  until the working agents finish.
- **No telemetry, no analytics, no account.** The only request ZenTerm makes on its
  own is an update check, which asks GitHub for a version number and sends nothing
  about you.

## Shortcuts

Defaults. Every one is rebindable in the config, and the command palette lists
your current shortcut for each action.

| Action | Default |
| --- | --- |
| Split right | ⌘D |
| Split down | ⌘⇧D |
| Move focus by direction | ⌘⌥ + arrow |
| Move a pane | ⌘⌥⇧ + arrow |
| Toggle bottom drawer | ⌘B |
| Toggle right drawer | ⌘\ |
| Select tab 1 through 9 | ⌘1 – ⌘9 |
| Workspaces | ⌘P |
| Workspace sidebar | ⌘⌃S |
| Peek a collapsed sidebar | ⌘S |
| Select workspace 1 through 9 | ⌘⌃1 – ⌘⌃9 |
| Command palette | ⌘⇧P |
| Scroll mode | ⌘⇧S |
| Settings | ⌘, |

Tool floats have no defaults. Each one takes the chord you give it in the
config.

## A look around

![The command palette filtered to "awake", listing the Keep Awake commands with their group, App, beside each](docs/images/palette.png)

The palette filters as you type and runs the selection on Enter. Each row leads
with its group's mark and carries the shortcut that runs it, read from your
config, so a rebind shows up here right away.

![A pane's header turned into a find field searching for "deploy", counting the second of five matches, with every match highlighted in the output below](docs/images/find.png)

⌘F turns the pane's header into a find field that searches the whole scrollback.
Matches highlight as you type and the field counts them. Enter steps to the older
match and shift+Enter to the newer one.

![The workspace picker listing the current workspace with its worktrees under it, an open workspace, a closed one, and the workspaces on an added machine](docs/images/workspaces.png)

The workspaces you named, each one a folder plus a layout, then the workspaces on
each machine you added.
ZenTerm does not scan directories to fill this list, so it holds only what you put
there. Several open at once in a window, each holding its own tabs, and the sidebar on ⌘⌃S lists them with
their worktrees and the agents running in them.

![An agent in the main pane handing a review to a helper, with the helper open as a float over it and both listed in the sidebar's Agents section](docs/images/agents.png)

An agent hands work to a helper with `zen pane run` and waits on it with `zen wait`.
The helper runs in a float you open from its row, so you can watch it or step in.

![The Keep Awake popover from the sidebar footer, holding the Mac awake until the working agent finishes](docs/images/keep-awake.png)

Keep Awake holds the Mac awake while agents work, from the cup in the sidebar
footer or the command palette. On battery it lets go below the charge you set.

![lazygit open as a tool float over the panes, with its own numbered panes, and the work still visible around it](docs/images/tool-float.png)

A float is one `float =` line in the config: a title, a command, and the chord
that toggles it. It opens over the work instead of taking a pane, so the panes
and drawers underneath keep their places. `persist:dir` keeps one warm per
repository. The first open is cold and every reopen is instant.

## Configure it

One file, `~/.config/zen-term/config`, in Ghostty's config syntax. Settings
writes the same file, so the two never disagree.
[`docs/config/config`](docs/config/config) is the annotated reference: every key,
its default, and what a bad line does.

![Appearance in Settings with the Zen Ink theme, accent color swatches, icon styles and window controls](docs/images/settings.png)

Picking a theme here writes the `theme =` line you would have typed. It applies
instantly, recoloring the terminal, the tabs, and the chrome while the pane is
still open. The pane and the file hold the same keys, so
editing either one gives you the same result.

## Build from source

```sh
git clone https://github.com/praxis-labs-io/zen-term.git && cd zen-term
bin/build-ghosttykit     # inits the vendor/ghostty and vendor/zen-server submodules, fetches Zig,
                         # builds GhosttyKit.xcframework + runtime resources
brew install mise
bin/build-zenterm-core   # builds ZenTermCoreFFI.xcframework and UniFFI Swift bindings from core/
bin/build-zenterm-server # builds ZenTerm Server.app from the vendor/zen-server submodule
bin/run
```

`bin/build-ghosttykit` takes a few minutes and reruns only when the ghostty pin,
the zen-server pin, or the script changes. `bin/build-zenterm-core` gets Rust from `mise.toml` and
reruns only when `core/`, `mise.toml`, or the script changes. `bin/build-zenterm-server`
gets Rust and Zig from `mise.toml` and reruns only when the zen-server pin, the
ghostty pin, `mise.toml`, or the script changes. You need Xcode 26 or later: the
package manifest declares `swift-tools-version: 6.2`, and the Metal compiler is
not in the Command Line Tools alone.

## Documentation

Release notes, documentation, and guides live at
[zenterm.io](https://zenterm.io).

- [zenterm.io/docs](https://zenterm.io/docs) walks through the app for someone
  opening it for the first time.
- [zenterm.io/docs/cli](https://zenterm.io/docs/cli) is the guide to `zen`, and
  [`docs/control-protocol.md`](docs/control-protocol.md) is the wire contract it
  speaks, for writing your own client.
- [`docs/config/config`](docs/config/config) and
  [`docs/config/workspaces`](docs/config/workspaces) are the reference files.
- [`docs/architecture.md`](docs/architecture.md) is how the app fits together.
- [`docs/swift-conventions.md`](docs/swift-conventions.md) collects the AppKit
  traps that cost us a release each.
- [`docs/releasing.md`](docs/releasing.md) is how a build gets released.
- [`docs/release-notes/`](docs/release-notes) is every version, curated.

## Contributing

Read [`docs/CONTRIBUTING.md`](docs/CONTRIBUTING.md). The short version: `bin/check`
is the gate, one branch is one pull request, and `AGENTS.md` holds the rules an
agent working in this repo follows. Report a vulnerability privately through
the repo's Security tab; [`SECURITY.md`](SECURITY.md) says how.

## License

MIT. See [LICENSE](LICENSE). Third-party notices ship inside the app and live in
[`Sources/ZenTerm/Resources/THIRD-PARTY-NOTICES.md`](Sources/ZenTerm/Resources/THIRD-PARTY-NOTICES.md).

Part of the [Zen family](https://github.com/praxis-labs-io) from Praxis Labs.
