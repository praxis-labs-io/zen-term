<div align="center">

<a href="https://zenterm.io"><img src="apps/macos/Sources/ZenTerm/Resources/Showcase/app-icon.png" width="96" height="96" alt="The ZenTerm icon"></a>

# ZenTerm

**One window for the terminals and agents on all your machines.**

A native macOS terminal and multiplexer, built on libghostty.

[Download for Mac](https://zenterm.io/download) · [Docs](https://zenterm.io/docs) · [Releases](https://github.com/praxis-labs-io/zen-term/releases) · [Website](https://zenterm.io)

</div>

![The ZenTerm window. The sidebar lists workspaces and agents on a Mac and a Linux machine, and one agent waits for an answer. Claude Code runs in the focused pane, beside a Markdown page and a shell.](docs/images/hero.png)

- **Every machine in one sidebar.** Add a Mac or a Linux machine over SSH. Its workspaces,
  panes and agents sit beside the ones on this Mac.
- **The work keeps running.** ZenTerm Server holds every pane in the background. Quit ZenTerm,
  lose the network or sleep this Mac, and programs on your other machines carry on.
- **See which agent needs you.** The Agents list shows each one as waiting, done, working or
  idle. macOS notifies you when one stops for an answer.
- **Agents can drive it too.** With the `zen` CLI, an agent starts helpers, builds and dev
  servers in panes you can watch, and waits on them.

## Install

[Download ZenTerm](https://zenterm.io/download), open the DMG, and drag **ZenTerm** onto
**Applications**. It needs an Apple Silicon Mac on macOS 15 or later. The app is signed and
notarized, and it updates itself.

**Welcome to ZenTerm** opens on first launch. It helps you set up workspaces, machines and agents,
and a connected agent can then show you around. **Help > Welcome to ZenTerm** replays it.

The `zen` CLI is on the `PATH` in every pane. To run it from another terminal or a script, link
it in:

```sh
sudo mkdir -p /usr/local/bin
sudo ln -s /Applications/ZenTerm.app/Contents/MacOS/zen /usr/local/bin/zen
```

## Work with agents

An agent hands work to a helper with `zen pane run` and waits on it with `zen wait`. The helper
runs in a float you open from its row in the sidebar. Read along, answer its question or take over
at the keyboard.

![A helper agent open in a float over the agent that started it, asking what a search box should do as the list scrolls. Its row in the sidebar has a red dot.](docs/images/agents.png)

ZenTerm offers to set up Claude Code, Pi or Antigravity when it sees one start in a pane. You can
also run the setup yourself:

```sh
zen setup claude
zen setup pi
zen setup agy      # Antigravity, in beta
```

Settings > Agents installs or removes each one. `--keep-edits` skips an integration you edited, and
`--remove` uninstalls it. `zen agy` starts Antigravity with `zen` commands allowed for that session.
For any other agent, ask it to run `zen guide harness` in a pane and follow it.

**Keep Awake** holds the Mac awake until the working agents finish, for a set time, or until you
turn it off. On battery it lets go below the charge you set.

`zen` also opens workspaces, tabs and pages, reads a pane's text, and makes, opens and removes
worktrees. The [zen CLI guide](https://zenterm.io/docs/cli) covers it all.

## Pages in panes

Open a site, a local dev server or a file beside your terminals. Markdown shows formatted, and a
local file reloads when it changes.

![Claude Code beside a release tracker it built, open as a page in the right drawer. The tracker counts the work done, in flight and waiting, and lists a question for you.](docs/images/pages.png)

An agent can open a page, read it and take a snapshot of it. Ask for a spec, a tracker or a set of
designs, and it builds one from a template in your theme's colors.

## Work across machines

1. Choose **Add Machine** in the command palette or in Settings > Machines, and pick a host from
   your SSH config.
2. ZenTerm logs in, asks SSH's questions in the app, and offers to install ZenTerm Server there. The
   app carries the Linux builds, for x86_64 and ARM64, so that machine downloads nothing.
3. Pick the machine's tile at the top of the sidebar, and open a workspace there as you would on
   this Mac.

![The sidebar filtered to a Linux machine, with its workspaces and agents. Pi runs in one pane on that machine and bash in another.](docs/images/machines.png)

Each pane runs on its own machine, in that machine's shell, folders and git. Paste a file or an
image into one, or drop a file on it, and ZenTerm sends it over first. A web link there opens on
the Mac you clicked from, and a `localhost` link reaches that machine's dev server.

`zen pane run --machine <name>` starts a command or a helper on another machine, and
`zen machine ls` lists the ones you added.

After a machine restarts, its panes come back in their tabs, each with a new shell in its last
folder. An agent that reported how to resume picks up its session. Other programs do not start
again. Some Linux machines stop a user's programs at logout. Add Machine says when one does, and
gives the command that changes it.

The [Machines guide](https://zenterm.io/docs/machines) has the details.

## Bring your own tools

Any command can be a tool float, a card over your work on a shortcut you pick: lazygit, your editor,
btop, a dev server. The panes under it keep their places.

![lazygit open as a tool float over a Claude Code pane, showing changed files, branches, commits and a diff](docs/images/tool-float.png)

A float is one line in the config, or a form in Settings > Tools. `persist:dir` keeps it running
between opens:

```
float = title:Lazygit command:"lazygit" key:cmd+g git:true persist:dir icon:git
```

- **Panes and drawers.** Split right or down, and move between panes by direction. Each tab has a
  drawer along the bottom and one down the right. Drag a pane, tab or workspace to move it, and its
  programs keep running.
- **Scroll mode and Find.** Move through the scrollback with `hjkl`, `w`/`b`/`e` and `{`/`}`. `v`
  and `V` select, and `y` copies. Find highlights each match in the scrollback as you type.
- **Neovim.** With [zen-navigator.nvim](https://github.com/praxis-labs-io/zen-navigator.nvim), one
  set of keys moves across Neovim splits and ZenTerm panes. With
  [zen-theme.nvim](https://github.com/praxis-labs-io/zen-theme.nvim), a theme change in ZenTerm
  changes your editor's colorscheme too.

## Workspaces and commands

<table>
<tr>
<td width="50%"><img src="docs/images/workspaces.png" alt="The workspace picker, listing workspaces and a worktree on This Mac, then the workspaces on a Linux machine"></td>
<td width="50%"><img src="docs/images/palette.png" alt="The command palette, listing favorite commands, then workspace commands with their shortcuts"></td>
</tr>
<tr>
<td valign="top"><b>Workspace picker, ⌘P.</b> A workspace is a folder plus a layout, on any of your machines. The list holds the ones you add. ZenTerm does not scan your folders to fill it.</td>
<td valign="top"><b>Command palette, ⌘⇧P.</b> Every action, with its current shortcut. ⌘K on a row makes it a favorite or changes its shortcut.</td>
</tr>
</table>

## Configure it

One file, `~/.config/zen-term/config`, in Ghostty's config syntax. Settings writes the same file, so
the two never disagree. [`docs/config/config`](docs/config/config) is the annotated reference: every
key, its default, and what a bad line does.

<p align="center"><img src="docs/images/settings.png" width="640" alt="Appearance in Settings, with the Zen Ink theme, accent color swatches, icon styles, the tab bar position and switches for window buttons and machine tiles"></p>

ZenTerm ships 67 themes and takes your own. A theme colors the whole app, not the terminal text
alone, and applies while Settings is open.

### Default shortcuts

You can change every one in Settings > Shortcuts or in the config.

| Action | Default |
| --- | --- |
| Command palette | ⌘⇧P |
| Workspace picker | ⌘P |
| New workspace | ⌘N |
| Split to fit the pane | ⌘⏎ |
| Split right, split down | ⌘D, ⌘⇧D |
| Move focus by direction | ⌘⌥ and an arrow |
| Move a pane | ⌘⌥⇧ and an arrow |
| Bottom drawer, right drawer | ⌘B, ⌘\ |
| Select tab 1 through 9 | ⌘1 to ⌘9 |
| Select workspace 1 through 9 | ⌘⌃1 to ⌘⌃9 |
| Show all machines | ⌘⌥1 |
| Select a machine, in sidebar order | ⌘⌥2 to ⌘⌥0 |
| Next waiting agent | ⌘⇧A |
| Dock or peek the sidebar | ⌘⌃S, ⌘S |
| Find | ⌘F |
| Scroll mode | ⌘⇧S |
| Settings | ⌘, |

The [shortcut reference](https://zenterm.io/docs/reference/keybinds) lists them all.

## Privacy

No telemetry, no analytics, no account. The only request ZenTerm makes on its own is an update
check, which asks GitHub for a version number and sends nothing about you.

## Build from source

You need Xcode 26 or later. The Command Line Tools alone do not include the Metal compiler.

```sh
git clone https://github.com/praxis-labs-io/zen-term.git && cd zen-term
xcodebuild -downloadComponent MetalToolchain
bin/build-ghosttykit       # takes a few minutes
brew install mise
bin/build-zenterm-core
bin/build-zenterm-server
bin/run
```

[`docs/CONTRIBUTING.md`](docs/CONTRIBUTING.md) says what each script builds and when to run it again.

## Documentation

- [zenterm.io/docs](https://zenterm.io/docs) starts with the first hour in the app.
- [`docs/config/config`](docs/config/config) and [`docs/config/workspaces`](docs/config/workspaces)
  are the reference config files.
- [`docs/control-protocol.md`](docs/control-protocol.md) is the wire contract `zen` speaks, for
  writing your own client.
- [`apps/macos/docs/`](apps/macos/docs) explains how each area of the Mac app works.
- [`apps/macos/docs/swift-conventions.md`](apps/macos/docs/swift-conventions.md) collects the AppKit traps that cost us a
  release each.
- [`apps/macos/docs/releasing.md`](apps/macos/docs/releasing.md) is how a build gets released, and
  [`docs/release-notes/`](docs/release-notes) holds the notes for every version.

## Contributing

Read [`docs/CONTRIBUTING.md`](docs/CONTRIBUTING.md). `bin/check` is the gate, one branch is one pull
request, and `AGENTS.md` holds the rules an agent working in this repo follows. Report a
vulnerability through the repo's Security tab. [`SECURITY.md`](SECURITY.md) says how.

## License

MIT. See [LICENSE](LICENSE). The terminal emulation is [Ghostty](https://ghostty.org)'s own, from
libghostty. Third-party notices ship inside the app and live in
[`THIRD-PARTY-NOTICES.md`](apps/macos/Sources/ZenTerm/Resources/THIRD-PARTY-NOTICES.md).

Part of the [Zen family](https://github.com/praxis-labs-io) from Praxis Labs.
