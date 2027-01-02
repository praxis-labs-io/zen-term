# Control protocol

The contract between a running ZenTerm and anything that drives it from outside,
`zen` first. ZenTerm implements the server; the wire types live in the
`ControlProtocol` target, which the app and `zen` both import.

## Transport

- `AF_UNIX`, `SOCK_STREAM`, one socket per app instance at
  `~/Library/Application Support/ZenTerm/control.<flavor>.sock`, so a relaunched
  app answers on the path its surviving shells hold. `<flavor>` is `app` for
  ZenTerm.app, `dev-app` for ZenTerm Dev.app, and `build-<8 hex>` for a bare
  `.build` binary, named for its executable's path. A second instance of a flavor
  that is already running listens on `control.<pid>.sock` instead.
- Newline-delimited (`\n`) UTF-8 JSON: one request per line, one response per
  line. A connection may send any number of requests. Responses come back in
  request order and are matched by `id`.
- A line longer than 64 KiB gets `bad_request` and the connection is closed. A
  connection that sends nothing for 30 seconds is closed.
- A line that is not a valid request gets an error response, never silence, and
  the connection stays open for the next one.

## Security

The socket file is `0600`, and its folder is created `0700` when missing. Every
accepted connection checks the peer with `getpeereid` and closes, unread, one
whose uid is not the app's. The server is on whenever the app runs.

Any process of that user can send any command and claim any `caller.pane`. `ssh.askpass`
is the one command whose answer is a secret, so it is checked against a token, not a
caller: each machine login, from Add Machine or Log In, gets a fresh random token, valid
only until that login's run ends. A process that can read the login's environment can read
the token too, so it stops blind callers, not one that targets the login. The app never
logs an askpass prompt or answer.

Pages the person opens on this Mac use WebKit's default store. Each other machine has a
persistent store for pages the person opens there. An agent has its own persistent store per
machine, shared by its split, tab, drawer, Scratch and float pages. A restored pane reopens its store.

A local caller with a live agent in its pane or an ancestor pane can use `page.navigate`,
`page.read`, `page.eval`, `page.console`, `page.wait`, `page.resize`, `pane.snapshot` and `pane.close` only on
pages its pane or a descendant opened in that agent's session. Other pages return
`not_found`. Local shell callers without an agent keep access to every page. These rules
apply to the claimed caller pane, which processes of the same user can supply.

For a page float, `page.read`, `page.eval` and `pane.snapshot` refuse while it is open. `pane.snapshot` refuses every other pane of the tab the float covers, so no caller reads
what the person types into it.

ZenTerm Server relays a request from a terminal on another machine with `caller.terminal`, the
terminal's address as this Mac's server names it. Any process on that machine can send one, so it
reaches only the pane showing that terminal. `page.open` opens beside it or in its workspace
when the tab belongs to that terminal's machine. A remote float in a tab belonging to another
machine has to use a tab on its own machine to open a page. `page.navigate`, `page.read`,
`page.eval`, `page.console`, `page.wait`, `page.resize`, `pane.snapshot` and `pane.close` reach only pages that pane opened
on its machine. `page.open` with `drawer` or `scratch` replaces only a page that pane opened, and is `refused` where
the drawer or Scratch holds anything else, even with `force`. Any other command is `refused`, and another pane's page is `not_found`.

A served folder listens on `127.0.0.1` only, where any process and any browser page on the Mac
can connect. Its URL's first path segment is a random token, and a request without it answers
404. So does a `Host` other than `127.0.0.1` or `localhost` with the port, which stops a DNS
rebinding page, and any path above the folder, a symlink out of it included. Anyone who holds
the URL reads every file below the folder while it is served. A folder on another machine listens
on that machine's `127.0.0.1`, and reaches this Mac through the page's forward, as below.

A forward for a page on another machine listens on this Mac's localhost, so any process of any
user here reaches that machine's port while the forward is up. It carries only a loopback port there
that a person or an agent loaded in a page.

## Discovery

Every pane, drawer and float pane shell on this Mac gets:

| Var                | Value                                                |
| ------------------ | ---------------------------------------------------- |
| `ZEN_CONTROL_SOCK` | Absolute path to this instance's control socket.    |
| `ZEN_PANE`         | This pane's local integer token for the nav protocol. |

A terminal the server runs also gets `$HC_TERMINAL_ID`, the terminal ID on the server
where its shell runs.

Tool floats get neither `ZEN_` variable. A pane on another machine also gets neither, and no
`ZEN_SOCK`, because each names this Mac's app. The socket path names the build, so a shell that outlives its instance
reaches a relaunch of the same build on the same `$ZEN_CONTROL_SOCK`. A pane that
reattaches to its program after the relaunch keeps its token, so that program's `$ZEN_PANE` still names it. Any other shell from
before holds a token no pane has.

The bundled CLI a machine login runs, for Add Machine or Log In, gets `SSH_ASKPASS` (the
`zen` beside the app), `ZEN_ASKPASS_TOKEN` and `ZEN_CONTROL_SOCK`, and its ssh asks
through them. No pane or float gets `SSH_ASKPASS` or `ZEN_ASKPASS_TOKEN`.

`zen` uses `$ZEN_CONTROL_SOCK` when something accepts a connect on it, and sends
`$ZEN_PANE` as `caller.pane`. Otherwise it lists `control.*.sock` in the folder above,
which on Linux is `$XDG_RUNTIME_DIR/zen-term`, or `/tmp/zen-term-<uid>` when that variable
is unset, empty or relative, skips any socket another user owns, and connects to each: one that accepts is a running instance. It uses the only live
socket. It exits 3 when there is none, and exits 3 listing them when there are several.
`zen --socket <path>` is used as given, with no fallback. `caller.pane` is `$ZEN_PANE` only
on the inherited socket. On any other socket, in a pane whose `$HC_TERMINAL_ID` the app's
`view` shows on the pane's own server session, `caller.pane` is that pane's token. That is
how a pane another Mac started, which carries no `ZEN_` variables, is the caller of its own
Mac's app. Otherwise zen sends no caller. Without `--socket`, every verb the server can answer
goes to the pane's own server, as its terminal, when several apps answer or the one found runs
another session. With `--socket`, the pane's terminal is the caller only when that app runs the
pane's own session.

## Requests

```json
{"v":1,"id":1,"cmd":"tab.select","args":{"tab":"w1.t3"},"caller":{"pane":31}}
```

- `v`: the protocol version the client speaks. Required. This build speaks `1`.
- `id`: an integer, echoed on the response. Required.
- `cmd`: the command name. Required.
- `args`: an object of the command's arguments. Optional, and absent or `null` means none.
  A field of the wrong type is a `bad_request`.
- `caller.pane`: the client's `$ZEN_PANE`, when it runs in a pane. Optional.
- `caller.cwd`: the client's own working folder, absolute, sent with `caller.pane`. Optional.
- `caller.terminal`: set only by ZenTerm Server on a request it relays from a terminal on another
  machine, as Security says. The pane showing that terminal is the caller. With no such pane the
  request is `not_shown`.

Unknown fields are ignored, in `args` too.

## Responses

```json
{"v":1,"id":1,"ok":true,"result":{...}}
{"v":1,"id":2,"ok":false,"error":{"code":"unknown_command","message":"There is no command named tab.explode."}}
```

`v` is the version the app speaks. `id` is `null` when the request had no
integer `id` that could be read. A command with nothing to return answers `{}`.

| Code                  | When                                                     |
| --------------------- | -------------------------------------------------------- |
| `bad_request`         | Not a JSON object, or `v`, `id` or `cmd` missing or the wrong type. |
| `unknown_command`     | `cmd` names no command.                                  |
| `unsupported_version` | `v` is newer than the app speaks; the response's `v` says which it does. |
| `not_found`           | A target names nothing that exists.                      |
| `ambiguous`           | A target names more than one thing.                      |
| `refused`             | The command would end running work or lose it, or does not apply to its target: a split in Focus Mode. Carries `details` when `force` would go ahead. |
| `failed`              | The app could not do it.                                 |
| `not_shown`           | A relayed `caller.terminal` is shown by no pane.         |

A `refused` error says what `force` would end:

```json
{"code":"refused","message":"Closing tab w1.t3 would stop npm run dev.",
 "details":{"closesWindow":false,"floats":[],"panes":[{"token":31,"title":"npm run dev","cwd":"/Users/me/app","busy":true}]}}
```

`panes` are the running panes and drawers, in the shape `zen list` prints, the running children
that `zen pane run` started from them included. `floats` are the
titles of running tool floats. `closesWindow` is true when the close would take a window with
it: its own, or another window whose last tab is a child that closes with it, whose running
floats are then counted too. The message says which.
A refusal from `zen worktree remove` adds `files`, the worktree's uncommitted and untracked
files, and `lostCommits`, the commits on it that no branch or other worktree holds.

Requests are decoded off the main thread, applied on it, and written back off it. The app
answers within 5 minutes, except `ssh.askpass`, within 10 minutes 5 seconds.

## Addressing

Use the terminal address for a pane when it has one. Pane targets accept terminal addresses,
names and numeric tokens. A page or a pane with no terminal address uses its token.
The terminal address survives an app relaunch when the server keeps the terminal.

A tab, workspace or pane name is stored on one line: each run of line breaks and other control
characters becomes one space. A tab or workspace name is also trimmed. An address reads the breaks in a
pane name or workspace title as one space too, and trims nothing.

| Thing  | Address                           | Notes                                         |
| ------ | --------------------------------- | --------------------------------------------- |
| Pane   | its terminal address, e.g. `"air/t7"`, its name, e.g. `"review"`, or its numeric token, e.g. `31` | A token is unique across the app and never reused, even by a relaunch of the same build. A pane that reattaches to its program after a relaunch keeps its token, name and parent; any other token from before is `not_found`. Drawers have tokens. A name is the one `zen pane run` gave it, unique among the open panes one parent started, and is sent as a string; a string of digits is read as a token. A name reaches `caller.pane`'s own pane of that name first, else the one open pane with it anywhere; more than one there is `ambiguous`. When `caller.pane`'s own pane of that name has exited, the name is `not_found`. A string no open pane has as its name reaches the pane showing the zen-server terminal at that address, e.g. `"t7"` or `"air/t7"`. A string that names one pane and is the terminal address of another is `ambiguous`. |
| Tab    | `w<window>.t<tab>`, e.g. `w1.t14` | Tab ids are minted per window, so the window is part of it. |
| Workspace | its folder as an absolute path, or its title | Matched across every window. A folder names a workspace on this Mac, never one on an added machine. A folder that exists also matches the folder the disk resolves it to, so a symlink to it does, and so does another spelling of its case on a volume that ignores case. An exact spelling wins over those, and an open workspace's folder is tried before the workspaces file's. The title is its current name, so after a rename the old one is `not_found`, except to `workspace.open`, which still reaches a renamed configured workspace through its entry's folder. More than one match is `ambiguous`. |
| Window | `w<window>`                       |                                               |

A command with no target acts on the caller: `caller.pane`, its tab, its workspace.
Without a caller it acts on the active workspace, tab and focused pane of the key window.
When no terminal window is key, because the app is in the background or a window like
About is in front, it acts on the frontmost terminal window. A `caller.pane` that names no
pane is `not_found`.

A close never falls back to the key window. Without a caller, `workspace.close`, `tab.close` and
`pane.close` with no target, and `page.open` with a `drawer` or `scratch` that holds something and no `pane`,
are a `bad_request` with or without `force`, and close nothing. `zen tab close` and
`zen workspace close` refuse the same way while no app runs. An `action` such as `close_tab` takes
no target, so it still acts on the key window, as its shortcut does.

Without `focus`, a command that opens something leaves the screen as it is: a new tab joins
its workspace's tab bar behind the active one, a new workspace joins the sidebar, and no
modal card, confirm, tool float or scroll mode closes. `workspace.switch`, `tab.select`
and `pane.focus` move the screen, since that is what they are for. `focus` switches to what was opened, as a click would,
and brings its window forward when it is not the key window. Closing the tab on screen
lands on its neighbour and closes a tool float or confirm over it, and leaves a modal card
open.

## Commands

### `view`

`args`: `pane`.

What the app shows: every window, its workspaces in sidebar order, each workspace's tabs in tab order, and each tab's panes in split order followed by its drawers, then its float panes in the order they
opened. A drawer is listed from its first opening until it closes, shown or hidden; a float pane
is listed while it is open, shown or hidden. Each workspace and tab also carries its `key`, the
UUID its layout document holds. The app answers this, not the layout document, which trails the
app by up to 5 seconds.

`server` names the app's ZenTerm Server, whose addresses the view's panes carry: `executable`,
and `session`, absent for the default one. With `pane`, a token or a terminal address, it
answers only the window, workspace and tab that hold that pane, with that pane alone, and
`not_found` when no window shows it.

`zen list --pretty` starts each pane's line with its terminal address or, when absent, its
token. The JSON from `zen list` starts each pane with `address` when present and keeps its
`token`. It takes `token`, `process`, `name`, `parent` and `parent_address` from the pane's
terminal in that server's `terminal.list`, by address. A pane the server does not list,
or a server `zen` can't read, keeps the app's fields.

```json
{"windows":[{"id":"w1","key":true,"workspaces":[{
  "title":"zen-term: feat-x","folder":"/Users/me/.zenterm/worktrees/zen-term/feat-x",
  "configured":true,"active":true,
  "worktree":{"name":"feat-x","parent":"/Users/me/src/zen-term"},
  "tabs":[{"id":"w1.t3","title":"zen-term","active":true,"size":{"width":2072,"height":880},"panes":[
    {"address":"t7","token":31,"title":"claude","cwd":"/Users/me/.zenterm/worktrees/zen-term/feat-x","busy":true,
     "bounds":{"x":0,"y":0,"width":2072,"height":880},
     "process":{"pid":81234,"program":"claude"},
     "agent":{"name":"claude","state":"waiting","status":"blocked","kind":"permission",
              "msg":"Claude needs your permission to use Bash","title":"Fix the build"}},
    {"address":"t8","token":32,"drawer":"bottom","title":"","busy":false,
     "bounds":{"x":16,"y":938,"width":2072,"height":290},"bounds_in":"window"},
    {"address":"t9","token":34,"title":"claude","busy":true,"name":"review","parent_address":"t7","parent":31,"first_task":{"sent":true}}]}]}]}]}
```

- `key`: the window is the key window. With no app, `zen list` prints one window with no `id`
  and no `key`, and no workspace or tab is `active`.
- `folder`: the workspace's folder. A workspace on an added machine has the folder's path on
  that machine.
- `machine`: the added machine a workspace runs on, by the name ZenTerm Server gives it.
  Absent for a workspace on this Mac.
- A workspace's `title` is its current name: a rename's while one is set, else its config
  title, else the name it opened with. An unnamed workspace uses the focused terminal's folder
  in its active tab, or the workspace's own folder if that pane is a page or has no folder.
- `worktree`: present when the workspace was opened from a worktree. `parent` is
  the folder of the workspace it belongs to.
- `token`: the pane's `$ZEN_PANE` token, from its terminal's `zen.pane` label. Absent for a
  terminal no app has given a pane, such as one started with `zenterm-server run`.
- `address`: the pane's terminal address on this Mac's server: `t7`, or `air/t7` for another
  machine's. Absent for a pane with no server terminal.
- `drawer`: `bottom` or `right`, absent for a pane.
- `float`: `true` for a float pane, a pane its tab owns that shows in the window's float card
  instead of the split tree, or a page float. Absent otherwise. A float pane closes with its tab
  and its parent like any pane, and with the agent above it (`zen pane run`), never splits, and
  `pane.close` on it leaves its tab open. A page float is listed with `kind: "page"` while it is
  open, and has no `bounds`.
- `title`: the title the program last set. A pane started with a command is titled with
  that command until its program sets one. Empty when nothing set one.
- `cwd`: absent when it is not known.
- `process`: the pane's foreground program: the shell at a prompt, else the job it runs.
  `pid` is its process group, which is also its leader's pid, on the machine the pane's
  terminal runs on, and `program` is the name that process was run as (`claude`, `zsh`), or
  its OS name when its arguments cannot be read. Absent when the terminal has not reported one.
- `agent`: present when the pane runs an agent. `state` is `working`, `waiting` or
  `idle`; `name` is absent for an agent that has not been named.
- `agent.status`: the agent's own OSC 7501 state word, as it sent it: `idle`, `working`,
  `done`, `blocked` or `error`. Absent for an agent that sends none. `kind` joins
  `blocked` when the agent says what it waits on: `permission`, `question` or `auth`.
  `msg` and `title` are the report's text, each absent when it sent none.
- `name`, `parent`: present for a pane `zen pane run` started, when it was given a name or run
  from a pane. `parent` is the token of the pane that ran it and `parent_address` its terminal
  address, each absent once that pane has closed. `first_task` is present in the answer of
  `zen pane run --wait`, and in `zen pane get` and `zen wait` for a pane whose task was not sent in
  time, with what became of it since.
- `tab_named`: `true` when the pane's tab has a name someone gave it, with Rename Tab,
  `tab.rename` or `tab = <name>` in the workspaces file. Absent while the tab's title follows its panes.
- `size`: a tab's canvas, the area its split panes share, in points. A drawer takes its width or
  height and a gap from the canvas. A tab that is not showing is laid out to the canvas of the
  one showing before the app answers, so a window resize or the sidebar reaches it. A tab
  omits `size` when a drawer takes the canvas's place in Focus Mode.
- `bounds`: the pane's frame in points, origin top left: within its tab's canvas for a split
  pane, within the window's content for a drawer or a float pane, which also carry
  `bounds_in: "window"`. In Focus Mode only the pane shown has `bounds`, the whole canvas for a
  split pane. A float pane that is hidden, a drawer that is closed, and any drawer or float pane
  of a tab that is not showing have none.
- `viewport`: the `width` and `height` in points a page lays out at, set by `page.open` or
  `page.resize`. Its `bounds` stay its pane's frame. Absent for a terminal, for a page that fills its pane,
  and with no app.
- `kind`: `page` for a page, a pane that shows a `WKWebView` instead of a terminal. Absent for a
  terminal. A page has a `token`, `title`, `name` and `parent`, `busy` false, and `url`, the
  page it shows. It has no `address`, `cwd`, `process` or `agent`, since no server terminal backs it.
  With no app, `zen list` lists a page from the layout document, with its `name`, the last
  `url` the app saved and its `file`, and no `token`.
- `file`: the path of the file or folder a page shows, on its tab's machine. Absent for a terminal
  and for a page that shows a site.

### `workspace.open`

`args`: `workspace` (required), `focus`.

Returns a workspace that is already open, in whichever window holds it, rather than
opening a second copy, including a configured one a rename moved off its config title,
which is found through its entry's folder. Otherwise opens the workspaces-file entry whose
folder or title matches, with its tabs and launch focus, in the caller's window. When neither matches it is
`not_found`.

```json
{"window":"w1","workspace":{"title":"zen-term","folder":"/Users/me/src/zen-term",
  "configured":true,"active":false,"tabs":[...]}}
```

`workspace` is in the shape `zen list` prints.

### `workspace.switch`

`args`: `workspace`. Switches its window to it.

### `workspace.rename`

`args`: `workspace`, `title` (required). Names the workspace for this session; the
workspaces file is never written. The `title` is trimmed, and an empty one clears the session rename and restores the
workspace's name according to the same rules as `zen list`.

### `workspace.move`

`args`: `workspace`, `step` (required, not 0). Moves the workspace that many places down its
machine's section of the sidebar, up when `step` is negative, and stops at the section's end. Its
worktrees move with it. A worktree moves among its workspace's worktrees instead, and stops at the first and
last of them. `workspace` names an open one: a closed workspace is `not_found`, and its worktrees move as a
block only by a drag in the sidebar. It never changes which workspace is active. Answers the machine's workspaces in their new
order, top first. `machine` is absent for this Mac, and `worktree` for a workspace that is not one. `refused`
when it is already at that end, or when its machine is not connected.

```json
{"window":"w1","workspaces":[{"title":"api","folder":"/Users/me/src/api"},
  {"title":"zen-term","folder":"/Users/me/src/zen-term"},
  {"title":"fix","folder":"/Users/me/src/zen-term-fix","worktree":{"name":"fix","parent":"/Users/me/src/zen-term"}}]}
```

### `workspace.close`

`args`: `workspace`, `force`. Closes each of its tabs. `refused` without `force` when
anything in it is running, or when it is the window's last workspace.

### `tab.select`

`args`: `tab`. Shows it, switching its window to its workspace first.

### `tab.move`

`args`: `tab`, and one of `step` (not 0) or `workspace`. `step` moves the tab that many places right in
its tab bar, left when negative, and stops at the end. `workspace` moves it to the end of that
workspace's tab bar, in the same window and on the same machine. The tab keeps its address, panes,
drawers, Scratch and floats, and its programs keep running. Its old workspace closes when it was the last
tab there. The active workspace and tab stay as they are unless `focus` is true, which shows the moved
tab. A move of the tab that is showing leaves the view on its old workspace, unless that closed it. Answers the workspace the tab
is in and its tabs, leftmost first. `bad_request` without exactly one of `step` and `workspace`.
`not_found` for a tab or workspace that is not open. `ambiguous` for a title two workspaces have.
`refused` when the tab is already at that end or in that workspace, when the workspace is in another window
or on another machine, or when the tab's machine is not connected.

```json
{"window":"w1","workspace":"api","folder":"/Users/me/src/api",
  "tabs":[{"id":"w1.t1","title":"api"},{"id":"w1.t3","title":"tests"}]}
```

### `tab.rename`

`args`: `tab`, `title` (required). The `title` is trimmed, and an empty one gives the tab back the
title its program sets.

### `tab.close`

`args`: `tab`, `force`. `refused` without `force` when anything in it is running, or when
it is the window's last tab.

### `pane.can_split`

`args`: `pane`, `dir` (required, `right` or `down`).

Answers whether the pane splits that way, and opens nothing. A drawer or a float does not split,
a `bad_request`. `refused` when the pane's tab is in Focus Mode, and `failed` when the pane is too
small to split.

```json
{}
```

### `pane.drawer` and `pane.scratch`

`args`: `tab` or `workspace`, `cwd`, `command`, `focus`. `pane.drawer` also needs `edge`, either
`bottom` or `right`. A workspace selects its active tab. With neither target, the command uses
the caller's tab, or the current tab when the caller is outside a pane. The terminal starts on
the target tab's machine, with its folder unless `cwd` names one. `command` is a shell line.
Without it, an empty drawer starts its configured command or a shell, and empty Scratch starts a shell.

A new pane starts hidden. `focus` shows it, focuses it and raises the window. A pane that already
exists keeps its visibility unless `focus` is true. With no `command`, the reply gives that
pane's address and token. With a `command`, the reply is `refused` and the existing pane stays
as it was. A drawer or Scratch holding a page is `refused` until that page closes. The app must be
running and the pane must have a server terminal.

```json
{"address":"t7","pane":31}
```

### `pane.focus`

`args`: `pane`. Shows its tab and focuses it, opening a hidden drawer or Scratch.

### `pane.close`

`args`: `pane`, `force`, `dry_run`. `refused` without `force` when the pane is running something. From
the pane's `parent`, the pane's own program and the children that close with it are not
refused over; anything else the close would end still is. The last pane of a tab closes the
tab, refused as `tab.close` would be. A drawer's terminal is not closed, and a drawer's page is.
With `dry_run`, it answers as the close would and closes nothing.

### `pane.place`

`args`: `pane` (required), `focus`.

Shows the terminal at `pane`, a terminal address that `zen pane run` started on this Mac's server,
in the window its labels name, as the app places any terminal of its server that no window shows,
and answers with its token. A token or a name is a `bad_request`, and a terminal no window can show
is `refused`. `focus` shows the pane and raises its window. `zen pane split`, `zen tab new` and
`zen workspace new` place their terminals through it too.

```json
{"pane":34}
```

A pane closes the children it started when it closes, and they close theirs, wherever they are
in any window, however it closes: `pane.close`, `tab.close`, `workspace.close`, its program
exiting, or the window closing. A close that would end a running child is refused without
`force`, and its `details` list that child; the app's close confirmation names it too. A
parent's own `pane.close` on its child is not refused over the child's work (`pane.close`).
A pane whose terminal is labeled `zen.outlive-parent` stays open when its parent closes; it then
has no `parent`. A float pane also closes once no agent runs in its parent or any pane above it.
Closing the pane of the last agent above it closes it, even under a pane that outlives that agent,
and is refused over its work as over a child's, from the closed pane's `parent` too. That agent
exiting closes it even when the agent's pane stays open, and is not refused. An agent that quits while its pane stays open closes nothing else.

### `pane.snapshot`

`args`: `pane` (required), `path`, `selector`.

Writes a PNG of the pane as it shows, a terminal or a page, header and corners included, at the
window's backing scale, and answers `capture: "window"`. A page with a `viewport`, in a tab or drawer that is not showing,
or whose window macOS will not capture because the screen is locked, is drawn from its page instead, at its page's size without the header, and answers `capture: "page"`;
one showing a failed load is `failed` with the error, and so is one in a drawer that has not opened since
the app launched, which has no size to draw at.
It writes to `path`, which must be absolute, or else to a new file in
`Caches/ZenTerm/snapshots`, which keeps the newest 64 automatic saves, readable only by the user.
A terminal in a tab that is not showing is `refused`, naming the tab, and so are a pane covered by a
float and a terminal whose window macOS will not capture because the screen is locked. A refused snapshot writes nothing.

```json
{"address":"t7","capture":"window","pane":55,"path":"/Users/me/Library/Caches/ZenTerm/snapshots/55-1797057879000.png","width":1100,"height":2200,"scale":2}
```

`address` is present for a server terminal. `scale` is the pixels per point, so `width / scale` is the image's width in points.

`selector` captures only the first element that CSS selector matches on a page, cropped to its drawn box, and
always answers `capture: "page"`. An element out of view is scrolled into it, and the page and every scroller that
moved go back to where they were, whether or not the capture succeeds. An element already in view does not scroll,
unless the page's `scroll-padding` or the element's `scroll-margin` asks for more room. An empty or invalid selector
is a `bad_request`. A terminal, no match, an element with no size, one larger than the page's viewport and one that
cannot be scrolled into it are `refused`. A page that moves the element, loads another document or does not answer
within 5 seconds during the capture is `failed`. The search does not enter iframes or shadow roots.

A relayed caller can't read this Mac's file, so its answer also carries `png`, the file's bytes in
base64, and its `path` is ignored.

### `pane.resize`

`args`: `pane`, and `width` or `height`: a number is a fraction of its tab's canvas above 0 and
at most 1, and a string such as `"440pt"` is points above 0.

Sets the ratio of the split nearest above the pane on that axis, so the pane spans that size as
nearly as the split's minimum sizes allow. The reply has the pane's token, its terminal
address when present, and its new `bounds`, as `view` gives them.
Focus stays where it is. Both or neither of `width` and `height`, or a size out of range, is a
`bad_request`, and so is a drawer or a float pane. A tab in Focus Mode is `refused`, and a pane
with no split on that axis `failed`. A hidden tab is laid out to the canvas first, as `view`
does. `zen pane resize <pane> --width 0.25` or `--width 440pt` sends it, needs the app and
prints the answer. With `--viewport`, `zen pane resize` sends `page.resize` instead.

```json
{"address":"t7","pane":55,"bounds":{"x":1554,"y":0,"width":518,"height":1180}}
```

### `pane.move`

`args`: `pane`, one of `toward` (`left`, `right`, `up` or `down`), `beside`, `between`, `swap`, `layout_edge`, `edge`,
`scratch`, `tab` and `new_tab`, `side`, `workspace`, `focus`. With `toward` it moves the pane one step in its
tab's layout. It exchanges places with the pane beside it, joins the row or column beside it, leaves its own for
the one around it, or takes the full height or width at that edge of the tab. Focus stays where it is unless
`focus` is true. A hidden tab is laid out first, as `pane.resize` does.

Answers the tab's new layout: its canvas `size`, and each tiled pane's token, terminal address when present, and
`bounds`, as `view` gives them. `refused` when the pane is already at that edge, in a tab in Focus Mode, or
when the workspace's machine is not connected. `failed` when the new layout would put a pane under its floor. A
pane in a drawer or Scratch, or a float pane, is a `bad_request`. `zen pane move <pane> --dir left` sends it.

Four more forms name a place in a tab's layout, as a drag of the pane does. `beside` (a pane) with `side` (`left`,
`right`, `up` or `down`) gives the moved pane that half of it. `between` (two panes) puts it on the divider that
separates them, where it takes an even share of their row or column. They must be neighbors in one row or column.
`swap` (a pane) trades places with that tiled pane of the same tab, and every split keeps its size.
`layout_edge` (`left`, `right`, `up` or `down`) puts it at that edge of the layout, at full height or width. `beside`
and `between` take their panes' tab, and `layout_edge` takes the pane's own tab or the one `tab` names. A tiled pane
moves inside its tab or to another, and a drawer's or Scratch's pane moves into the layout. The answer is the layout
of the tab the pane is now in. `refused` when the pane is already in that place, when the `between` panes are not
neighbors, when the target tab is in Focus Mode, and for what a move to another tab refuses. `failed` when the layout
would put a pane under its floor. A `swap` pane in another tab is `refused`, and a drawer's or Scratch's pane cannot swap. A `beside`, `between`
or `swap` pane that is not tiled is a `bad_request`, as is `beside` without `side`. `zen pane move <pane>` sends `beside` and `side` from `--left-of <other>`, `--right-of <other>`,
`--above <other>` (`side` `up`) or `--below <other>` (`side` `down`), `between` from `--between <a> <b>`,
`swap` from `--swap <other>`, and
`layout_edge` from `[--tab w1.t3] --edge down`.

With `edge` (`bottom` or `right`) in place of `toward`, the pane moves into that drawer of its own tab, or of the one
`tab` names, and the drawer shows. A pane already there swaps: it takes the exact place the moved pane left, in the
layout or in another drawer. The answer lists tiled panes only, so the moved pane is not in it.

With `scratch` true in place of `toward`, the pane moves into Scratch of its own tab, or of the one `tab` names.
Scratch stays hidden unless `focus` is true. A pane already there swaps as a drawer's does, and the answer leaves the
moved pane out the same way.

With `float` true in place of `toward`, the pane becomes a float of the agent that started it, over the tab that holds
that agent's pane. The app first asks the terminal's server to end it with its parent again (`terminal.end_with_parent`),
and changes nothing when the server refuses. The pane then loses the `zen.outlive-parent` label, so it closes with its parent. When
the move is refused after that call, as when the agent ended while it was out, the app sets the pane back to outlive its
parent. If that fails too, the message says the pane now ends with its parent. The float stays hidden unless
`focus` is true, and the answer leaves it out.

With `tab` (an address like `w1.t3`) or `new_tab` in place of `toward`, the pane leaves its tab for that tab, or
for a new tab in its own workspace or the one `workspace` names by folder or title. A drawer's or
Scratch's pane can name its own tab, which moves it to the end of that tab's layout. Exactly one of `toward`,
`beside`, `between`, `swap`, `layout_edge`, `tab`, `edge`, `scratch`, `float` and `new_tab` is given, except that `tab` can go with
`layout_edge`, `edge` or `scratch`, and `workspace` goes only with `new_tab`: anything else is a
`bad_request`, as is a float pane, or a page with `float`. The pane keeps
what it shows, its token and its address, and joins the end of the target's root run. Its float panes go with it, and a page it floated stays.
A tab left with no tiled pane closes, and a workspace left with no tab closes. When that close would stop a
running program, the tab stays and a new shell takes the pane's place. The answer is the layout of the tab the pane is now in.

A tab's only tiled pane sent to that tab's empty drawer or Scratch leaves a new shell in its place, the one that
drawer or Scratch starts when first shown, a drawer's configured command included.

`refused` when the target is a tiled pane's own tab, or the drawer or Scratch the pane is in, when the target is in another window, on another machine or in Focus Mode,
which does not stop a move to Scratch, when the pane is the only one in its tab, the new tab would open in the same workspace and closing the tab would stop
nothing, and when the workspace's machine is
not connected. A move to a float is `refused` when no agent started the pane, when the pane that did is closed or in
another window, when no agent runs in it or above it, and when the terminal's server is older than
`terminal.end_with_parent`, with a message that says to update it. `failed` when the target's layout has no room for another pane at the floor, which a drawer or Scratch never is, when the pane's terminal has not
started, or when its server did not answer, with a message that says the pane may already end with its parent when the
terminal's record does not show the change. `not_found` for a pane, tab or workspace that is not open. `ambiguous` for a pane name or workspace title
that two have. `zen pane move <pane> --tab w1.t3`, `--new-tab [--workspace <name>]`
`[--tab w1.t3] --drawer bottom` `[--tab w1.t3] --scratch` and `--float` send it.

```json
{"tab":"w1.t3","size":{"width":1200,"height":800},
  "panes":[{"address":"t8","pane":56,"bounds":{"x":0,"y":0,"width":596,"height":800}},
    {"address":"t7","pane":55,"bounds":{"x":604,"y":0,"width":596,"height":800}}]}
```

### `pane.arrange`

`args`: `pane`, `arrangement` (required), `focus`. Answers and refuses as `pane.move` does. It is `refused` when the
pane has no row or column to change.

| `arrangement` | Does |
|---|---|
| `flip_vertical` | reverses the nearest column that holds the pane |
| `flip_horizontal` | reverses the nearest row that holds the pane |
| `equalize` | gives each member of the pane's own row or column the same share |
| `equalize_all` | does that for every row and column in the tab |

`zen pane arrange <pane>` with `--flip vertical`, `--flip horizontal`, `--equalize` or
`--equalize-all` sends it.

### `pane.dock`

`args`: `pane`, `focus`. Turns an agent float into a tiled pane at the end of the root run of its
tab: the right of a row, the bottom of a column. `pane` defaults to the caller's. The terminal keeps
running and keeps its address and token. It keeps its `parent`, so its notes still reach a live
parent, and gains the `zen.outlive-parent` label, so it stays open when its parent closes or the agent
above it exits. `pane.move` with `float` turns it back. The app first asks the terminal's server to let it outlive its
parent, and changes nothing when the server refuses. When the tab loses its room while that call is out, the app sets the
float back to end with its parent. If that fails too, the message says the float now outlives its parent. The reply has the pane's token, its terminal address,
and its new `bounds`, as `view` gives them. Focus stays where it is unless `focus` is true. A pane that is not an agent float is a `bad_request`: a tiled pane, a drawer,
Scratch or a page. `refused` when the float runs on another machine than its workspace, when the tab
is in Focus Mode or has no room for another pane at the floor, or when the terminal's server is older than
`terminal.outlive_parent`, with a message that says to update it. `failed` when the float's terminal has not
started, or the server did not answer, with a message that says the float may already outlive its parent when the
terminal's record does not show the change. `zen pane dock <pane>` sends it, needs the app and prints the
answer.

```json
{"address":"t9","pane":61,"bounds":{"x":1040,"y":0,"width":512,"height":1180}}
```

### `page.open`

`args`: `address` (required), `pane`, `dir`, `new_tab`, `float`, `drawer`, `scratch`, `force`, `name`, `focus`, `wait_for`,
`width`, `height`, `outlive_parent`, `viewport`.

Opens a page and loads `address` in it: a URL with a scheme, a file that exists, a host (a
loopback host loads over http, any other over https), or else a web search for the text. A
relative file is read against the caller's `cwd`. An address that is empty, holds a control character
such as a line break, or is an http or https URL with no host answers `bad_request` with the reason,
and `page.navigate` refuses it the same way. With a `dir` it splits `pane` toward `dir`;
with no `dir`, or with `new_tab`, it opens in a new tab behind the active one, in `pane`'s
workspace. `pane` defaults to the caller's. A drawer, Scratch or float `pane` can't be split, and answers `refused`. `name` names the pane, and the caller is its `parent`. With `outlive_parent: true`, the page does not close when its parent closes, while keeping `parent` while the parent is live. A drawer or Scratch page still closes when its tab closes, including when its parent was the tab's last pane. `focus` shows
it. `width` with `dir` `right`, or `height` with `dir` `down`, sizes the new pane as `pane.resize` does, and the
answer then carries the `bounds` it reached; a size with any other `dir`, or with `new_tab`, is a `bad_request`,
and in a tab in Focus Mode it is `refused` before anything opens. `zen pane open <page> --split right --width
440pt` sends it.

With `viewport`, a string such as `"390x844"`, the page lays out at that width and height in points from its first
load, whatever its pane's size, and the answer carries `viewport` as an object. `"fill"`, the default, lays it out at
its pane's size. Each side is a whole number from 1 to 8192. It opens in a new tab only: `viewport` with `dir`, `drawer`,
`scratch`, `float`, `width` or `height` is a `bad_request`. See `page.resize`.

With `drawer`, either `right` or `bottom`, it opens in that drawer of the tab of `pane`, and the drawer opens
without taking focus. An existing page in the caller's website store loads `address`, keeps its token, takes the
new `name`, `parent` and `outlive_parent`, and fills the drawer. A local agent can replace only a page it can reach. Another page in a drawer of the agent's own tab is
`refused`, and one in another tab's drawer is `not_found`, even with `force`. A shell caller opening a drawer with
an agent's page replaces it with a new page in the shell caller's store. An idle shell there closes. One running a program is `refused`, naming what would end, unless `force` is
true. The caller's own drawer is `refused` even with `force`, since the page would close with its caller. Without a caller, a drawer that
holds anything needs a `pane`. In a
tab in Focus Mode on another pane, the drawer shows once Focus Mode ends, or at once with `focus`. A drawer keeps its edge's size, so `drawer` with `dir`, `new_tab`, `float`, `width` or `height` is a
`bad_request`.

With `scratch: true`, it opens in Scratch of the tab of `pane`, by every rule above for a drawer: what it replaces, what it
refuses, what `force` ends and what a reused page keeps. Scratch covers its tab and takes focus when it shows, so the
page opens there hidden, and `focus` shows it. A Scratch that is already showing keeps showing, with the new page.
`scratch` with `dir`, `new_tab`, `drawer`, `float`, `width` or `height` is a `bad_request`.

With `float: true` it opens a page float over the tab of `pane` instead: a page a person acts on,
such as a login, an OAuth consent or a config page. The float shows at once, with no `focus`, since
the person has to act on it, and shows the tab under it. It closes when the person closes it, clicks
outside it or its tab closes, and with its parent, and the layout keeps none. While it is open,
`page.read`, `page.eval` and `pane.snapshot` on it are `refused`, and so is `pane.snapshot` on any
other pane of its tab, since the float covers them: a caller could read what the person types.
`page.navigate`, `page.console`, `page.wait` and `pane.close` work on it as on any page. Its
sign-ins land in the caller's website store for the tab's machine. A float covers its tab at the float's size, so
`float` with `dir`, `new_tab`, `width` or `height` is a `bad_request`. `float` with `outlive_parent` is a `bad_request`, since a page float closes with its tab and parent. To wait for a float, use
`page.wait` with a URL, or without `url` to wait for a message from `window.zen.send(value)`.
Opening one with `wait_for` is a `bad_request`, and navigating one with `wait_for` is `refused`.

A file loads over http, never as a `file:` URL. ZenTerm Server serves the file's folder, or a folder
named itself, on `127.0.0.1`, so the page has a real origin and its `fetch`, XHR and module scripts
load files beside it. The answer's `url` is that http URL, while the pane's header and its saved
layout keep the file's path. A folder loads its `index.html`. Every page loading files from
one folder shares its server, which stops when the last of them closes or leaves the folder's
history. A page showing a file of a served folder reloads when a file its pages have requested
changes, is deleted or appears, at its scroll position, once for a burst of writes. The watch
reads only the files pages have requested from the folder, so a write to any other file reloads nothing. A folder the server cannot serve answers `error` with the reason. Markdown files ending in `.md` or `.markdown` render in the app's theme.
`page.read` returns the rendered text.

A page belongs to the machine of the tab it opens in. In a tab on another machine, an http
address to a loopback host is that machine's: the page loads it through a forward ZenTerm Server
adds on the machine's shared ssh login, opening one with keys or an agent when none is up. The
forward keeps the port on this Mac when it is free, else takes another, and `url`, the layout and
`page.read` keep the machine's address. A load or reload after the login ended adds the forward
again. A machine added with a command has no shared login, so its load answers `error` with why.
The forward ends with the last page that loaded through it. A file path there is the
machine's too, read without looking at this Mac's disk: its server serves the folder on its own
`127.0.0.1`, and the page loads it through a forward. A path there can't start with `~`, since this
Mac does not know that machine's home.

The answer waits until the load settles, about 15 seconds at most:

```json
{"pane":41,"url":"http://localhost:3000/","title":"My app","status":200}
```

`status` is the HTTP status of the main document the pane shows, for a page restored from its
history too. It is absent for a page not loaded over http, such as a `data:` URL. A status such
as 404 is not an `error`: the page loaded, and the caller reads `status` to tell. A file a page
opened from a file asks for and its folder no longer holds is an `error`, `No file at <path>.`

`error` says why a load failed, with `pane` still set so the caller can close it. `url` is then
the address that failed, and a load that never got a response leaves `status` out.

With `wait_for`, an answer to a load that settled waits until the page's visible text contains
`wait_for`, 15 seconds at most, across loads the page makes on its own. Past that it answers
`error`: "The page did not show "Ready" within 15 seconds."

### `page.navigate`

`args`: `pane` (required), and `address` or `navigation` (`back`, `forward` or `reload`),
`wait_for`.

Loads `address` in the page, read as `page.open` reads it, or moves through its history.
Answers as `page.open` does once the load settles, and waits for `wait_for` as it does.
The page keeps its `viewport`.

### `page.resize`

`args`: `pane` (required) and `viewport` (required), as `page.open` takes it.

Sets the size the page lays out at, in points, without a reload. No pane moves. `"fill"` returns the page to
its pane's size. It answers once the page reports the new size:

```json
{"pane":41,"viewport":{"width":768,"height":1024}}
{"pane":41}
```

The second answers `"fill"`. A page that does not report the size within 2 seconds, as when a script holds it in a
loop, answers `failed` and keeps the size. A page under a failed load answers at once, and its next load uses the size.
A page float is `refused`, and a terminal or a page the caller cannot reach is `not_found`.

The size sets width, height, viewport units and size media queries. It does not emulate a phone: the page
keeps a desktop user agent, a fine pointer and hover. A page larger than its pane is drawn smaller, in proportion,
so all of it shows, and still reports its own size and `devicePixelRatio`. The size goes with the page to a drawer, a
split, Scratch, another tab or window, and into Focus Mode. The layout does not store it, so a page fills its pane after a relaunch.

### `page.read`

`args`: `pane` (required), `links`.

Answers as `page.open` does, with `text`, the page's visible text. While a failed load covers the
page, it answers that `error` with no `text` or `links`. With `links: true` it also
answers `links`, each rendered link in document order with its `text` and absolute `url`:

```json
{"pane":41,"url":"http://localhost:3000/","title":"My app","text":"…","links":[{"text":"Docs","url":"http://localhost:3000/docs"}]}
```

Once the page has downloaded a file it also answers `downloads`, oldest first, each with the
`path` it saves to, its `state` (`in_progress`, `done` or `failed`) and, when failed, its
`error`. A page that has downloaded nothing leaves `downloads` out:

```json
{"pane":41,"url":"https://example.com/","title":"Example","text":"…","downloads":[{"path":"/Users/me/Downloads/app 2.dmg","state":"done"}]}
```

When the document is wider than the viewport it also answers `overflow`, both widths in CSS
pixels, so a page that scrolls sideways is visible to an agent though macOS's overlay scroll
bars hide it at rest. A page that fits leaves `overflow` out:

```json
{"pane":41,"url":"http://localhost:3000/","title":"My app","text":"…","overflow":{"document":1029,"viewport":1000}}
```

A response WebKit cannot show, one sent as an attachment, and a link with the `download`
attribute can save to `~/Downloads`. ZenTerm blocks downloads from subframes. An app-requested
download saves on its own. For a download the page requests, a confirmation names the file and
site. Download saves the file. Cancel keeps the page open. A name already taken on disk or by
a download in progress takes the lowest free number before its extension, `app 2.dmg`.
A page keeps its downloads for as long as it is open.

A rendered link has a box: one under `display: none` or `visibility: hidden` is left out, and
one scrolled out of view is kept. Only `http`, `https` and `file` URLs are listed, the ones a page
loads, so `page.navigate` takes any listed `url` as it is. A link's text is its visible
text, else its `aria-label`, else its `title`, else its image's `alt`.

A page that has not answered the read within 10 seconds of settling, as when its script holds it
in a loop, gets an error. A reload, or closing the pane, frees it.

### `page.eval`

`args`: `pane` (required), `script` (required), `animate`.

Waits for the load to settle as `page.read` does, then runs `script` as the body of an async
function in the page's own world, so it reads the page's globals and can `await`. Answers with
the value it returns, as JSON, and `null` when it returns nothing:

```json
{"pane":41,"value":{"width":1280}}
```

A thrown exception answers an error with its message. So does a value `JSON.stringify` cannot
encode, a script not finished within 10 seconds, and a load that replaces the document first. The
script travels in the request line, so the 64 KiB line limit caps its size.

A page that no pane is showing gets no animation frames, its CSS animations stop and its timers slow
down. With `animate: true` it animates until the script ends, and `document.visibilityState` is
`visible`. Nothing on screen changes, and the page keeps its size, viewport and scroll position. The
script starts once the page has its first animation frame. A page that is showing runs the script as it
does without `animate`. The answer then carries `animated`:

```json
{"pane":41,"value":{"opacity":"1"},"animated":true}
```

It is `refused`, and the script does not run, while ZenTerm's window is covered, minimized or on another
space, ZenTerm is hidden, the screen is locked, or the page gets no animation frame within 2 seconds. When
the window becomes hidden during the script, the answer has `animated: false` and an `error` that says why,
and a script that failed adds the reason to its own error. The page goes back to its pane when the script
ends, fails or runs out of time, wherever the person has moved that pane, and at once when they show it.
`pane.snapshot` works during the call and does not end it. A reload ends it with an error, as it does
without `animate`.

### `page.wait`

`args`: `pane` (required), `url`, `exact_path`, `timeout`.

With `url`, answers once the page's main frame goes to a URL that contains `url`. With
`exact_path: true`, the full percent-encoded path must equal `url`; a callback named in the
login page's query does not count. The reply has the `pane.wait` answer's shape, as `pane.get` reports the pane:

```json
{"reason":"url","url":"http://localhost:8765/callback?code=4f2a","pane":{"token":41,"kind":"page",…}}
```

A URL the page went to before the wait began counts, so a person who finished first still
answers. So do a URL a script pushes, a redirect, and one whose scheme the page cannot load, such
as a native app's callback.

Without `url`, only the page's recorded open `parent` pane can wait (`refused` otherwise). It
holds until the page calls `window.zen.send(value)`, answering `message` with that JSON `value`:

```json
{"reason":"message","value":{"choice":"a"},"pane":{"token":41,"kind":"page",…}}
```

Either wait answers `closed` when the page closes first, and `timeout` after `timeout` seconds,
90 by default and 600 at most. Reopening a drawer or Scratch page under a new `parent` ends any message waits
held by the former parent with `closed`. The app holds its answer past `longestReplyWait`, up to
605 seconds; relayed waits from another machine run in 30-second slices to stay under `app.call`'s
120-second cap.

Served folders and loopback hosts (`localhost`, `*.localhost`, `127.0.0.1`, `[::1]`, `0.0.0.0`) get
`window.zen.send(value)` on their main frame only; non-loopback sites and subframes get none and
cannot post. `window.zen.send(value)` returns a Promise and rejects when `value` cannot serialize
as JSON, exceeds 16 KiB in UTF-8, or contains `<zen` or `</zen` in any case. When no `page.wait` is
held, the app looks up `PaneRecord.parent`, refuses when the parent is missing, closed, at a shell,
has no server terminal (direct local panes must use `zen wait`), or is blocked waiting on the user.
Before sending, it verifies the parent's live foreground process on ZenTerm Server and queues
`<zen from="<token> <name>">...</zen>` (or `<zen from="<token>">` when unnamed, with no `reply`
attribute) via `terminal.send` with `caller` unset, `force: false`, `queue: true`, the agent's
`set_aside` key when it has one, and `enter: true`.

### `page.console`

`args`: `pane` (required), `after`.

Answers at once, with no wait for a load, with the page's console entries, oldest first: its
`console.warn` and `console.error` calls, uncaught exceptions and unhandled rejections, and
elements that failed to load. `after` answers only the entries past that sequence number.

```json
{"pane":41,"entries":[{"seq":3,"kind":"load","text":"img did not load","source":"http://localhost:3000/logo.png"},{"seq":4,"kind":"exception","text":"TypeError: x is undefined","source":"http://localhost:3000/app.js:12"}]}
```

`kind` is `warning`, `error`, `exception` or `load`. `source` is a script's file and line, or
the URL that did not load. A page keeps its last 200 entries across loads, and `seq` keeps
counting past the ones it drops. A script in the page's world forwards them, so only the main
frame's are kept. A `fetch` or XHR that fails is not an entry unless the page logs it.

### `worktree.open`

`args`: `path` (the worktree, absolute), `workspace` (the folder of its entry in the
workspaces file, absolute), `focus`.

Opens a workspace on a worktree, nested under the workspace it was made from, in the window that
has that workspace open, else the caller's window. A worktree already open in any window is
answered as it is, and none is opened. `focus` switches to it. One the app is removing is `failed`.
A `workspace` with no entry, or a `path` git does not list as one of its worktrees, is `not_found`. It answers `{"window":"w1","workspace":{...}}`, the workspace in
the shape `zen list` prints.

### `worktree.close`

`args`: `path` (the worktree, absolute), `dry_run`.

Closes every tab open in the worktree in any window, and answers once they close. With
`dry_run` it closes nothing and is `refused` when closing them would stop running work or
close a window, its `details` saying what; it answers `{}` when closing them ends nothing.
A worktree the app is removing itself is `failed`.

### `action`

`args`: `name` (required).

Runs a keymap action by its config name, like `toggle_sidebar` or `split_vertical`, in the
same window a command with no target acts on. It goes through the same gate as the
action's shortcut: with a card or confirm open, it does what the shortcut does there, which
can be nothing. `close_pane` with the agent picker open always does nothing, so a command
never ends an agent the person has only selected. The aliases a `keybind` line accepts work
too. `toggle_float:<id>` takes the id of a configured float. A name that is not an action is
`not_found`, and its message lists every action.

### `shortcut`

`args`: `name` (required), the same action token as for `action`.

Reads the macOS app's current keymap without running the action or requiring a key window.
The result is `{"name":"toggle_sidebar","shortcut":"⌘⌃S"}`: `name` is the canonical
action token, even when the request uses an alias. `shortcut` is the display text the app
uses, or `null` when the keymap has no chord for the action. Where several chords are bound,
the app picks the same one it displays, by the lowest keybind chord token. An unknown action
is `not_found`. The lookup does not read terminal shortcuts or macOS menu shortcuts outside
the app keymap.

### `ssh.askpass`

`args`: `token`, `prompt` (both required), `ssh_pid`.

Asks a person the question a machine login's ssh asks (`prompt`, verbatim), in that
login's setup card, and answers `{"answer":"<text>"}` once they reply. `token` must be
the login's `ZEN_ASKPASS_TOKEN`; any other is `not_found`. `ssh_pid` is the asking ssh,
which tells a repeated question (the last answer didn't work) from the same text asked by
a ProxyJump's own ssh. A host key question answers exactly `yes` or nothing. A cancelled or
ended login answers `failed`, as does a newer question from the same login. A client that
closes its connection withdraws the question.

## `zen`

`zen list` prints the result as JSON. `zen list --pretty` prints an
indented tree instead, with each drawn pane's `bounds` as `550×1180`, followed by `in window`
for a drawer or float pane. Exit codes: 0 ok, 1 the app or the server answered with an error or didn't
answer within 10 seconds (5 minutes for `worktree.open` and `worktree.close`, 10 minutes 10 seconds as askpass, and
for a wait on this machine's server its `--timeout` plus 15 seconds), 2 usage,
3 no instance or the connection failed. A command that needs the app exits 3 with
"ZenTerm is not running on this Mac. `zen pane focus` needs its window.", naming itself. A wait (`zen wait`, `zen pane send --wait`, `zen pane run --wait`) prints
its answer, then exits 0 for `stopped`, `output`, `no_children` or `exited` with `exitCode` 0, 4 for `exited` with
any other `exitCode` or none, 5 for `timeout` and 6 for `message`. A wait on `children` exits 4 when any child's
`reason` is such an `exited`, unless the wait answered `timeout` or `message`. It leaves out a child an agent
closed, unless that close is the news that ended an `any` wait. `zen wait <pane>` exits 1 with no answer when a
`--keep` pane is at its shell.

`zen --version` prints the version of the ZenTerm.app it sits in, through a symlink too, or on a
Linux machine the version of the release that installed it, and `0.0.0+src` for a build from source. A response whose `v` is newer than the protocol `zen`
speaks is refused with exit 1, before its result is read, and the message names both
versions.

Each command is `zen <noun> <verb>`: `zen workspace open|new|switch|rename|close`,
`zen tab new|select|rename|close`, `zen pane run|split|drawer|scratch|open|navigate|eval|console|focus|close|send|keys|interrupt|read|get|snapshot` and
`zen worktree list|create|open|remove`, with `--focus` and `--force` for those fields.
`zen machine ls` prints the server's `machine.list` JSON with `here` set to the local machine name
from the server handshake when available. `machines` lists added machines with their names, states
and facts. Add Machine in the app adds and removes them.
`zen action <name>` runs a keymap action. `zen shortcut <name>` prints the `shortcut` result
as JSON. It exits 0 for a bound or unbound action, 1 for an app error such as an unknown action,
and 3 when no app is reachable for the session. On error it prints no JSON. `--socket` can
name the app to query. In a pane, discovery does not substitute an unrelated app's keymap.
The lookup does not fall back to a server or to default shortcuts.

`zen awake on [--for <duration>]|off|status` goes to this
machine's server, never the app: `on` and `off` hold and release the machine the caller's pane runs on,
and need a pane. Each prints `{"on":…,"pane":…,"panes":[{"pane":"t5","name":"build","remaining":2700}],
"batteryStop":10}`, with `pane` the caller's own hold. `--for` takes hours, minutes and seconds in that
order, like `90s`, `45m`, `2h` or `1h30m`, a week at most, and a number without a unit is a usage
error. `zen wait <pane>` waits on a pane, taking
`--output` and `--timeout`, or `--url` on a page (or no `--url` on a page to wait for a
`window.zen.send` message), and prints the answer as JSON, or with `--pretty` as the lines Short wait answers, below, lists.
With `ZEN_ASKPASS_TOKEN` set, exactly one argument and a parent named `ssh`, `zen` is ssh's askpass: it sends the
argument as `ssh.askpass`'s `prompt`, with `$ZEN_CONTROL_SOCK` and its parent's pid, prints
the answer, and exits 0. It never reads stdin. With `SSH_ASKPASS_PROMPT=confirm` it exits 1
without asking, which ssh reads as no; with `none`, a notice, it exits 0. Any failure exits 1,
or 3 without an instance, and prints neither prompt nor answer.
`zen context [--agent claude|pi|agy]` prints, as text, what an agent in this pane is told when its
session starts. It gives the pane's terminal address, or its token when it has no address,
and its machine's name from the server's hello. For a helper it gives the parent's address
and the `zen pane send` command that reaches it, with the parent's token if the address is missing
or matches another terminal's name. A parent on a Mac that added this machine is named by the address
this machine's server gives it, `<that Mac's name>/t1`, or `<that server's id>/t1` when that name was
taken here as it connected, which `zen pane send`, `read`, `get` and `wait` reach, and only
those verbs naming it fetch it from that Mac. It reads this machine's server alone, with or
without an app, unless `--socket` names one, and fails with exit 1 outside a pane.
The session hooks `zen setup` installs print it, gated on `$HC_TERMINAL_ID`. When `pane get` has a
`last_typed` for the pane, the first line also names that machine and how long ago, rounded down
to whole minutes, hours or days. For a machine with no name it says so, and to ask which it is.
`zen context --agent claude --hook-input` reads Claude Code's SessionStart input from stdin and remembers,
under its `session_id`, the server id of the machine the person last typed from, or this machine's
when nobody has. Each session has its own file under the user's cache folder, `ZenTerm/told-machines`,
and the 64 used last stay.
`zen context --agent claude --prompt-hook` is the UserPromptSubmit hook. It reads `terminal.get`
for `$HC_TERMINAL_ID` straight from `$HC_TERMINAL_SOCKET`, a plain call that never starts a server,
and prints one line when `last_typed.machine` differs from the session's record:
``The person now types from the machine `air`, not `desk`. Open pages and give steps for `air`.``
For a machine this server has not added, it says the person types from a machine zen has no name
for, and to ask which it is. It then records the new machine. It prints nothing and records it when the session has no record,
and prints nothing and keeps the record when the server is too old to report `last_typed`, a relay
names no machine, or a call fails. `server.status` and `machine.list` name the machines only on a
change, and every call shares one 1 second deadline. It always exits 0. A `send`, `keys` or
`zen pane send` never sets `last_typed`, so a prompt another pane sent never reads as a switch.
It ends with how that agent should run a wait, and without `--agent`, how any agent should. Pi's plain text is for
the extension and skill earlier builds installed, and leaves that out, since that skill has it. `zen context --agent pi --native` is for an extension that adds
`zen guide skill` itself: it carries addresses and Pi's facts, with no names and no step to load the skill.
`zen guide [<topic>]` prints Markdown that ships with `zen`: how to do one kind of work (`run`, `helpers`, `pages`,
`show`, `machines`, `awake`, `layout`, `move`), how to teach the user ZenTerm (`start`), the zen skill (`skill`), or how to set up an agent `zen setup` doesn't cover
(`harness`). Without a topic it lists them. An unknown topic is a usage error that names them. It reads no socket.
`zen page new <template> <name>` copies a page template that ships with `zen` (`tracker`, `spec`, `designs`,
`phone` or `blank`) into a new folder, and prints the path of its `index.html` and a line that names its `RECIPE.md`.
A bare name makes the folder among the pages the workspace keeps in `~/.zenterm`
([Kept pages](../core/docs/storage.md#kept-pages)). Text that holds a `/` or starts with `.` or `~` is the path of the folder
to create. It opens nothing and reads no socket. An unknown template is a usage error that lists them. It exits 1 when
the folder exists, and writes nothing there. For a name, it says to update the page that has it.
`zen page list` prints the workspace's kept pages by name, as `{"pages":[{"name":"release","path":"/..."}]}`. `path` is
the page's `index.html`, or its folder when it has none. With no pages it prints an empty list and creates nothing. It
reads no socket.
`zen context --agent agy --hook-json` returns the same message as Antigravity SessionStart
JSON: `{"injectSteps":[{"systemMessage":{"systemMessage":"..."}}]}`. It reads the hook's input from
stdin and prints nothing when `rootConversationId` differs from `conversationId`, a built-in subagent.
Input without both ids gets the message.
`zen setup claude`, `zen setup pi`, and `zen setup agy` install zen's integration for
their agent: the `zen` and `zen-start` skills and a session hook, for Claude Code also a prompt hook, or for Pi an
extension alone, which adds `/zen-start` as a command. Each takes `--remove`. Use `--keep-edits` to install
missing or outdated integrations. The command reports why it skipped an edited,
newer, or current integration and exits successfully. Without it, the command replaces
an unedited copy from any build. `zen setup pi` removes an untouched `skills/zen/SKILL.md` that an earlier build
installed, names one it keeps, and says to run `/reload` in open Pi sessions after a change.
`/zen-start` alone asks, then opens a new workspace for the lesson and hands it to a new session there.
`/zen-start --pane <address>` is that handoff, for `zen guide start` and for any other caller that starts a lesson. The
caller opens one new workspace per lesson, with the user's consent, and starts the agent in its pane with the pane's
terminal address written out, as in `claude '/zen-start --pane t90'`, `pi '/zen-start --pane t90'` or
`zen agy -i '/zen-start --pane t90'`. The agent starts the lesson there, without asking again, only when its own pane has
that address, the pane's `$HC_TERMINAL_ID`. The same text in any other pane reads as `/zen-start` alone. Passing the
variable instead of its value would match in every pane.
Antigravity discovers the `zen` plugin under `~/.gemini/config/plugins/zen`. The plugin's
`hooks.json` registers the SessionStart hook, and `skills/zen/SKILL.md` and `skills/zen-start/SKILL.md` register the `zen` and `zen-start` skills.
`zen agy [arguments...]` launches Antigravity from a pane and allows `zen` commands without
prompting. Antigravity replaces each permission list that `--settings` names and keeps the others,
so the launcher passes the `allow` rules from `~/.gemini/antigravity-cli/settings.json` plus
`command(zen)`, for that session only. The user's `ask` and `deny` rules stay in effect. It leaves out `command(zen)` when the user's `ask` rules name
it. It never writes the file. A missing file passes `command(zen)` alone, and a file it can't read
or decode stops the launch with an error that names the file. Programs launched in ZenTerm panes run with the pane
shell's permissions; Antigravity's own sandbox setting stays unchanged. It forwards arguments to
`agy` and refuses a caller-supplied `--settings`. Before it starts Antigravity, it asks the server
at `HC_TERMINAL_SOCKET` for the pane's `terminal.get`, over a plain socket call that never starts a server and
gives up after 2 seconds. With no answer it exits 3, and with a refusal 1, and starts no Antigravity. Either
message names plain `agy` as the way on without `zen`. A closed app doesn't stop the launch.
`zen lesson <claude|pi|agy>` is internal and left out of `zen --help`. Onboarding runs it as the lesson pane's first
program. It reads `HC_TERMINAL_ID`, exits 1 unless that is a terminal on the pane's own server, such as `t90`, and
replaces itself with the agent, given `/zen-start --pane t90` as one argument. Antigravity starts as `zen agy -i` does.
A command that returns something prints it as JSON, except `zen pane read`, which prints text. `zen pane read --since-task` sends `since: "task"`, and says on stderr when the
answer is `truncated`. Every `zen pane` verb but `run`, and `zen wait`, takes its pane as an
argument or as `--pane`, and both is a usage error. `split`, `send`, `read` and `get` act on this
pane without one. `zen pane send` reads two arguments as the pane and the text, and one as the text.
It reads UTF-8 text from standard input when the text argument is `-`, or when there is no text
argument and standard input is not a terminal. Use `--pane` to target a pane with no text argument.
Empty standard input is a usage error. Reads stop when standard input or a task file exceeds
16 MiB. The same limit applies to the encoded JSON request.
`zen pane send --wait` and `zen pane run --wait` take `--timeout` and `--pretty` and print the answer as
`zen wait` does. `zen pane send` without `--wait` prints `{"queued":true}` when the send was queued,
and nothing when it arrived. `zen pane run --wait` also takes `--output`.
`zen pane split` splits to the right unless `--dir down` says otherwise.
`zen pane drawer <bottom|right>` and `zen pane scratch` take `--tab <id>` or `--workspace <id>`,
`--cwd <dir>`, `--focus` and an optional command after `--`. A single command argument is a
shell line. With multiple arguments, zen quotes each one as for `pane run`. Relative folders
are read against the caller's folder. `~` and `~/` use the target machine's home. These commands
use the app socket, even when the tab's terminal runs on another machine.
`zen pane keys [<pane>] <key>... [--force]` takes the keys as the arguments after the pane, or as
every argument with `--pane`, and a name that is not a key is a usage error.
`zen pane run [--name [--replace]] [--task <text>|--task-file <path>] [--split right|down] [--float|--tab] [--pane] [--machine] [--cwd] [--focus] [--keep] [--outlive-parent] [--wait [--output]] <command>` takes `--float` and `--tab` as below, and both together is a usage error. It takes
everything after `--` or starting with the first positional argument as the command.
Use `--` before the command to pass a literal `--socket` to it. An unknown option before the
command is a usage error. One argument is a shell line as
written; several are each quoted, so `-- sh -c 'sleep 1'` arrives as typed. A leading `--help` or
`-h` prints the help, and `-- --help` runs `--help`. A pane argument,
`zen wait`'s included, is a token when it is all digits and a name otherwise.
`zen workspace new` takes its folder and `--title`, and `zen workspace rename <title>` takes the workspace
as `--workspace`. `zen worktree create <branch>` takes `--base <branch or commit>`, `--current` or
`--existing`, one at most, and opens a workspace on it only with `--open` or `--focus`.
`zen worktree open` and `remove` take a folder when it starts with `/`, `~` or `.`, and a branch or a
folder's name otherwise. The worktree verbs run in `zen` itself, as Worktree verbs says. `zen` sends
folders as absolute paths, read against its own folder, and refuses a `pane run --cwd` or
`workspace new` folder that does not exist. `zen pane run --machine` sends `--cwd` as a folder on
that machine instead. A workspace argument is a folder when it
starts with `/`, `~` or `.`, and a title otherwise. A refusal prints what it would stop,
one line each. A worktree refusal lists the files it would lose first.

### Worktree verbs

`zen worktree list`, `create`, `open` and `remove` run in `zen`'s own process on the machine it runs
on, with no app there. `zen` runs git and the carry itself, reads that machine's workspaces
file, and reaches the layout through that machine's server. `open`, `--open` and `--focus` need an app on
this Mac, and without one exit 3 before git runs.

- **The workspace** resolves to its entry in the workspaces file. `--workspace` names it by folder
  or title, an open workspace of that name first, then an entry when none is open or the layout
  can't be read. Without it, the folder `zen` runs in decides, or for `open` and `remove` a folder argument: a
  folder in a linked worktree counts as the same folder in its repo's main checkout, and the
  deepest entry inside the main checkout that holds it wins, however case or a symlink spells
  either. Two entries at that depth are `ambiguous`. With no such entry it is the caller's
  workspace in the layout, a worktree workspace standing for the workspace it was made from. One
  on another machine is `refused`, since git runs where `zen` runs. A folder with no entry is
  `refused`.
- **`list`** prints the worktrees of the entry's repo, its main checkout left out:
  `{"worktrees":[{"path":"...","branch":"feat/x","head":"4f1c...","locked":false}]}`. `branch` is
  absent for a detached checkout.
- **`create`** makes a worktree on a new branch cut from the default branch. `--current` cuts it
  from what the entry's checkout is on instead. `--base` names a branch or commit, including a
  branch named `default` or `current`, and one git can't find fails. `--existing` checks out a branch that already exists. It
  copies the entry's `carry` into the worktree and writes no layout. `--open` then sends
  `worktree.open`, which adds the workspace to the layout. It prints
  `{"path":"...","carry":{"carried":[".env"],"skipped":[...]}}`, plus `window` and `workspace` when
  it opened one. `skipped` holds what was there to copy and did not arrive.
- **`open`** finds a worktree as `remove` does, and one that doesn't exist is `not_found`. It sends
  `worktree.open` and prints `{"path":"...","window":"w1","workspace":{...}}`, with no `carry`,
  since it copies nothing.
- **`remove`** finds the worktree on that branch, else in a folder of that name, else at that folder;
  a name two worktrees share is `ambiguous`. A locked worktree is refused even with `--force`.
  Without `--force` it is refused when the worktree holds uncommitted or untracked files or
  commits no branch holds, or git can't say, or when closing its tabs would stop running work or
  close a window. With an app answering, the app counts and closes those tabs through
  `worktree.close`, as `workspace close` goes through the app. With none, `zen` closes this
  machine's tabs whose workspace is the worktree's, or whose first pane opened in it, in the layout
  document, and ends their terminals. A layout document `zen` can't read refuses the remove. The
  branch stays.

### Pane verbs on the server

`zen hello`, `zen pane get`, `read`, `send`, `keys` and `interrupt`, and `zen wait`, go to this
machine's ZenTerm Server whether or not the app runs, found as below. `zen hello` prints
`{"app":"<version>","protocol":1}` once the server answers.

- A pane resolves by token, name or terminal address, including an address like `air/t7`.
  For a drawer or Scratch started by this app's server, its token in the app's view resolves
  to the address shown there. Otherwise, a token resolves
  by the `zen.pane` label of a terminal whose `zen.started-by` label is this server's core id,
  or that has no such label. Two such terminals with one token are `ambiguous`, naming both addresses. A pane whose terminal ended
  answers to its token or name while no live one has it, the newest when several did, the
  caller's own first. Outside a pane a verb needs its pane named: it is a `bad_request` without
  one. While the app answers, the verbs use the server its `view` names. A `--socket` app that
  answers but fails `view` fails the verb, and a socket nothing answers runs it on this shell's
  server.
- `zen pane get --pretty` prints one pane's line in the same format as `zen list --pretty`.
  `zen pane get` prints JSON in the shape `view` uses, with `address` before `token` when both
  are present. `token` comes from the app's view for those drawers and Scratch. Otherwise, `token` and `parent`
  come from the `zen.pane` labels. This label lookup omits the token for terminals on another
  machine or terminals another Mac's app started here. `address` and `parent_address` are their
  terminal addresses. An agent is named by the app's word, `claude` for the
  `claude-code` it reports. While the app answers, `zen pane get` and `zen wait` use the server its
  `view` names, and each pane the view shows keeps the app's facts, with `process`, `name`,
  `parent` and `parent_address` from the server, as `zen list` does. Such a pane also
  carries `canvas`, its tab's `size`.
  A terminal pane a person has typed into carries `last_typed`: `{"machine": "air", "seconds_ago": 41}`,
  from the server's `last_typed`. `machine` is this server's own name for its machine, or the name it
  added the machine under, and absent for a machine this server has not added. `last_typed` is
  absent when nobody typed there and when the server is too old to say.
- `zen pane read` sends `terminal.read`: the rows the server's screen shows, or with `--lines`
  the last that many lines of the screen and the history above it. When `how` says a full-screen
  program is showing, only rows with text count, and the blank rows between them still print.
  `--since-task` sends `since: "task"`, which on a full-screen program reads the screen showing.
- `zen pane send` sends `terminal.send` with `queue: true`, and `caller` from
  `$HC_TERMINAL_ID`. Into Claude Code, text with `--enter` other than a slash command also sends
  `set_aside: "ctrl+s"`. Text containing `<zen` or `</zen`, in any case, is a `bad_request`, since
  it could pass for the envelope the server wraps a send from another pane in:
  `<zen from="t3 lead" reply="zen pane send --pane t3 --enter">text</zen>`. The server queues a send while
  a person has a draft in the pane, typed on any Mac's viewer, and types it once the draft is sent
  or cleared. A queued send prints `{"queued":true}`. `--wait` holds as `zen wait` does on the turn the send started.
  Sends and first tasks share the server's paste encoder. With bracketed paste enabled by the
  receiving program, it preserves line feeds inside one paste. Otherwise, it encodes line feeds
  as carriage returns. It replaces unsafe control bytes, such as Escape, with spaces in either mode.
- `zen pane keys` sends `terminal.keys`, each key named as the server names it, `shift+tab` and
  `ctrl+c` for `shift-tab` and `ctrl-c`. `zen pane interrupt` sends `terminal.interrupt`: Esc to
  a program that reports its status, Ctrl-C to any other, with the caller, so an exit that its parent's interrupt causes
  sends that parent no note. An agent the app lists that reports no
  status gets Esc through `terminal.keys`.
- Into an agent blocked on the user, a send or keys without `--force` is `refused`:
  "Pane 34's agent is waiting on the user for permission, and that decision is the user's.
  Nothing was sent." A parent's send or keys into its own child blocked on a `question` are
  not refused. From a pane that runs an agent, or one with such a pane above it, `zen` sends `force: true`
  only to an agent blocked on a `question`, and never with `queue`. A caller whose pane or parent this server can't
  find is limited the same way. `zen` makes this check, not the server: it reads the block before it types, so a
  prompt that changes in between is still answered. A pane from `zen pane split`, `zen tab new` or
  `zen workspace new` records no parent, so a command an agent starts there is not limited.
- `zen wait` sends `terminal.wait` with its `timeout`, at least 1 and 600 at most; a longer one
  waits 600 and the answer carries `timeoutCapped: 600`. The server's `status` and `not_started`
  print as `stopped`, `exit` as `exited` with `exitCode`, the last 40 lines as `text` and the
  server's `ended_by_user` as `endedByUser`, and `output`, `timeout` and `message` as themselves. The server's `from`
  prints as `from`, with the sender's pane name as `fromName`. A wait on a pane ends for a message
  from that pane only. From a pane whose agent reports itself as `pi`, `zen wait` and
  `zen pane run --wait` send `any_message: true`, so a message from any pane ends it: Pi reads one only
  once the command it runs has ended. `--target-only` leaves it out, for a wait Pi runs in the background. That does not reach a wait on another machine's pane, since
  messages arrive at the caller's own server. `--children any|all` waits on the caller's
  children, each listed with its `pane`; `any` answers with the news of the child that had it,
  `all` with `stopped`, and no children with `no_children`. A child the caller closed with
  `zen pane close` is no news, even to a wait already running: once a `dry_run` of `pane.close`
  succeeds, zen sends `terminal.kill` with the caller, then closes the pane by its token. It needs
  a caller, so outside a pane
  it is a `bad_request`. `--output` takes a pane, not `--children`. A pane that runs no agent
  answers when its program exits, not when a command at its shell prompt finishes. A pane labeled
  `zen.kept`, without `--output`, ends its wait as `zen pane run --keep --wait` does: once the terminal's own
  shell is in front, `zen` says so on stderr and exits 1.
- The server notes a parent agent when a child it ran stops, blocks, works again or exits,
  wrapped in the child's envelope. The app sends no notes. An exit note says when a person
  ended the child: `ended when the user closed its pane` after a `terminal.kill` with
  `by_user: true`, and `exited with code N after the user quit it` for an exit within 10 seconds
  of a `terminal.user_quit`. The finished terminal's record and a wait on it carry
  `ended_by_user`, `close` or `quit`, which `zen wait` prints as `endedByUser`. Every kill `zen`
  sends has `by_user: false`: an agent's close is not the user's. The app sends `by_user: true`
  when a person closed the pane: the close shortcut, a menu item or close button, a person's tab,
  workspace or window close, and Quit and End Programs. Its `pane.close`, `tab.close` and
  `workspace.close` send `by_user: false`. When a person quits an app a pane launched, by a
  keyboard Cmd-Q, a mouse click on Quit ZenTerm or Quit and End Programs, or the Dock's Quit,
  the app sends `terminal.user_quit` for `HC_TERMINAL_ID` straight to the socket in
  `HC_TERMINAL_SOCKET`, waiting up to 300 ms, before it exits. It never starts a server to send
  it. A posted Cmd-Q, AppleScript, an updater and a logout send nothing.

### Short wait answers

With `--pretty`, a wait prints one `key: value` line per fact it has, in this order. Text a program or
page wrote is kept to one line or indented two spaces, so it never reads as a key. `zen` exits with
the same code as without it.

| Key | Holds |
| --- | --- |
| `reason` | the answer's `reason` |
| `from` | for a message, the sender's address and name, or `the user`, and unless it has a `value`, that it arrives as your input |
| `value` | a page's message as JSON on one line |
| `url` | the URL a page went to |
| `pane` | the pane's address, or its token when it has none, and its name |
| `first task` | only when it was not sent: `kept` and the `first_task` reason while the server keeps it, else `not sent` and why |
| `screen` | below it, the `first_task` `text` of a kept task |
| `status` | the agent's status, with what it waits on: `blocked on question` |
| `status text` | the `msg` in the agent's own status report, never the message that ended the wait |
| `program exit code` | on `exited`, the program's code, or `unknown` |
| `ended by user` | `quit` or `close` |
| `timeout capped` | on `timeout`, the seconds waited when the asked timeout was longer |
| `output file` | the file `zen pane run --wait` saved |
| `more output` | the `zen pane read` that prints more, when there is no file |
| `last lines` | the program's last lines that are not blank, below it |
| `children` | below it, one line per child: its pane, then its news or status |
| `closed by an agent` | how many children it left out, each a pane killed with no `ended_by_user` |

A wait on one pane prints nine lines at most. The news that ends an `any` wait lists every child, closed
ones too.

### `zen pane snapshot`

`zen pane snapshot <pane> [--selector <css>] [--out <file>]` sends `pane.snapshot`, with `--selector` as `selector`
and `--out` resolved against the current folder as `path`, and prints the answer. It needs the app, and exits 3 without it.
Relayed from another machine, as Page verbs says, it writes the answer's `png` to `--out`, or
else to a new file in that machine's temporary folder, and prints that file as `path`.

### Page verbs

`zen pane open <address> [--split right|down | --tab | --float | (--drawer right|bottom | --scratch) [--force]] [--pane] [--name] [--focus] [--wait-for <text>]
[--width <size> | --height <size>] [--viewport <size>] [--outlive-parent]` sends `page.open`, with `new_tab: true` unless `--split` names a
direction, `--float` sends `float: true`, `--drawer` sends `drawer` or `--scratch` sends `scratch: true`, and prints the answer. `--outlive-parent` sends
`outlive_parent: true`, so the page does not close with its parent; a drawer or Scratch page still closes with its tab. `--float` takes no `--outlive-parent`. `--force` sends
`force` and needs `--drawer` or `--scratch`. Neither takes `--split`, `--tab`, `--float`, `--width`, `--height` or the other. `--width` needs `--split right` and
`--height` `--split down`, and `--float` takes neither, else it is a usage error; a size is a fraction
such as `0.3` or points such as `440pt`. `--viewport` sends `viewport`, `390x844` or `fill`, and takes no `--split`,
`--drawer`, `--scratch`, `--float`, `--width` or `--height`.
`zen pane resize <pane> --viewport <size>` sends `page.resize` and prints the answer. `--viewport` takes no `--width`
or `--height`.
`zen pane navigate [<pane>] (<address> | --back | --forward | --reload) [--wait-for <text>] [--pane <pane>]` sends
`page.navigate`. `--wait-for` sends `wait_for`, and empty text is a usage error.
`zen pane eval [<pane>] <script> [--animate] [--pane <pane>]` sends `page.eval` and prints the answer, and a blank
script is a usage error. `--animate` sends `animate: true`, and an answer without `animated` is an error, since that
ZenTerm is too old to know it. `zen pane console [<pane>] [--after <seq>] [--pane <pane>]` sends `page.console` and prints the answer. Each takes
the pane as an argument or with `--pane`, and neither or both is a usage error. Each needs the app, and exits 3 without it. An answer with `error` prints in full,
then the error on stderr, and exits 1. Each, and `zen pane read` on a page, waits 30 seconds
for the app's answer, and 45 with `--wait-for`.

A page lives only in the app. When the app answers and its `view` lists a pane with
`kind: "page"` at the address `zen` was given, by its token, else by its name among the
caller's children first, then any pane's:

- `zen pane read` sends `page.read` and prints each part of the answer in a block of its own, with
  a blank line between blocks:

  ```
  <page-data part="text" nonce="8f3a1c09d2b47e65">
  the page's text
  </page-data nonce="8f3a1c09d2b47e65">
  ```

  `zen` makes the nonce, a random 64-bit number in hex, after the app answers. It is new for each
  read and the same in all its blocks. `part` is `text`, `links` or `downloads`:
  - `text` holds the last `--lines` lines of `text` with that option, which does not count the
    markers. Empty text prints an empty block. An answer with no `text`, which a failed load
    gives, prints no `text` block.
  - `links` prints when `--links`, which sends `links: true`, finds any: one line per link, its
    text, a tab, its URL. On a terminal pane `--links` exits 1.
  - `downloads` prints when `downloads` is present: one line per download, its path, a tab,
    `in progress`, `done` or `failed`, and for a failure a tab and its `error`.

  When `overflow` is present it prints last, outside the blocks: `Overflow: the page is <document>
  px wide in a <viewport> px viewport, so it scrolls sideways.` An `error` goes to stderr as
  one line, its line breaks printed as spaces. `--since-task` exits 1.
- `zen pane get` prints the pane from the `view`, with `canvas`, its tab's `size`.
- `zen pane close` sends `pane.close` by its token, with `force`.
- `zen pane send`, `keys` and `interrupt`, and `zen wait <pane> --output`, exit 1 and send
  nothing.
- `zen wait <pane>` without `--url` sends `page.wait` with no `url` and `--timeout`, and prints its
  answer. It exits 6 on `message`, 4 on `closed`, and 5 on `timeout`.
- `zen wait <pane> --url <text>` sends `page.wait` with `--timeout`, and prints its answer.
  `--exact-path` requires a path starting with `/` and sets `exact_path`. It
  exits 0 on `url`, 4 on `closed` and 5 on `timeout`. Both waits wait for the app's answer 10 seconds
  past `--timeout`. `--url` takes no `--output` or `--children`, and on a terminal pane it exits 1.

`zen list --pretty` prints `page`, any `viewport` as `viewport 390×844`, the `url` and any `file` on a page's line.

`--socket` names the app to use. For `zen pane open`, `navigate`, `eval`, `console`, `wait`,
`snapshot` and `resize --viewport`, the local app takes precedence when it shows the calling terminal. Otherwise
`zen` checks the terminal's `zen.started-by` label. When the label names another server,
`zen` sends the request through `app.call` to that server. Its app receives the pane's terminal
as `caller.terminal`. `zen pane open` there takes no `--pane`. These verbs exit 3 with why when
the relay app is unavailable or no longer shows the caller.

Without `--socket`, `zen pane read` and `close` with a target try the starter relay first.
If the relay has no matching page for the caller or cannot reach an app showing the caller,
`zen` tries a matching local page opened by the caller. The caller's server resolves the
terminal when neither route finds a page.

### `zen pane run`

`zen pane run` starts its terminal on this machine's ZenTerm Server with `terminal.run`, whether or
not the app runs, and prints `{"pane":34,"address":"t7"}`, with `first_task` when it has a task.

- The command runs in a login shell, as the app starts a pane: the shell the `shell` and
  `shell-args` keys of this machine's config name, else `$SHELL`, with ghostty's shell integration,
  the app's binaries on `PATH` (the folder the server reports as its machine's `bin`, else `zen`'s
  own), `ZEN_SOCK` copied from `zen`'s environment, and with the app answering its control socket as
  `ZEN_CONTROL_SOCK`. A float or split also takes the environment its tab's workspace config
  gives, under those variables. The pane closes when its program exits,
  with any exit code. `--keep` drops it to that shell instead, and the server restarts that shell
  when the terminal is lost, unless the command ends in its shell's own `exit` or, under zsh, an
  interrupt ends it.
- The terminal carries the labels the app places it by: `zen.place` (`float`, `tab`, or
  `right:<address>` and `down:<address>` for a split), `zen.tab`, `zen.workspace`, `zen.pane` (the
  next token after every token the server's terminals and the app's `view` hold), and `zen.name`,
  `zen.parent` and `zen.outlive-parent` when it has them, and `zen.kept` with `--keep`. The caller's terminal is its parent. A
  lock file per server in the temporary folder records the last token a run took, so two runs at
  once never take the same one.
- Without `--split` it opens a hidden float pane in the tab of `--pane` (the caller's by default),
  or a new tab in that pane's workspace. `--float` opens a float and `--tab` a tab. With neither, it
  is a float when an agent runs in the caller's pane, without `--outlive-parent`, with `--pane` in
  the caller's window; a tab otherwise. A float stays hidden until its row in the Agents list,
  `pane focus` or `--focus` shows it. `--float` is refused unless an agent runs in the caller's
  pane or a pane above it, and when `--pane` is in another window than the caller's. `--float` or
  `--tab` with `--split`, `--float` with `--outlive-parent`, and `--cwd` with `--split` are a
  `bad_request`. A `--pane` on another machine is a `bad_request`: the run starts on this one
  unless `--machine` names another.
- It starts in `--cwd`, else in `zen`'s folder when `--pane` is the caller's, else in the folder
  that pane last reported. An inherited folder that no longer exists, such as one inside a removed
  worktree, starts at the folder that workspace's worktree came from, else the workspace's own.
- `--name` is refused when a live terminal the caller started has it. `--replace` closes that pane
  once the new one is placed, as `zen pane close` would. A refusal leaves it open and ends the new
  terminal. `--replace` with
  `--split` on the pane it closes is a `bad_request`.
- `--task` and `--task-file` are mutually exclusive. `--task-file` reads a UTF-8 file on the
  caller's machine. Relative paths use the caller's current folder, even with `--cwd` or `--machine`.
  Both pass the text as `terminal.run`'s `task`. The server sends it in the caller's envelope
  once the program's first OSC 7501 report says it is ready, `idle` or `done`, and answers
  `first_task: {"sent":true}`.
  Otherwise `sent` is `false` and `reason` says why: `blocked` when the first report was
  `blocked`, `not_ready` when it was `working` or `error` or the program ended first, and
  `no_status` when no report came in 60 seconds. `text` is the last 20 lines on the screen, such as
  the prompt it waits at. With `kept: true` the server keeps the task and sends it once the
  program reports `idle` or `done`, so it must not be sent again. The server never answers the
  prompt. It gives the task up when the program works on something else first, ends, returns to its
  shell or is not ready within an hour, and `why` says which. Its note tells the parent when a kept
  task goes in or is given up. Without `kept` the task is not sent. A task with a
  `<zen` or `</zen` tag, in any case, is a `bad_request`.
- With the app answering, a split first asks `pane.can_split`, `--replace` closes through
  `pane.close`, and the started terminal goes to `pane.place` with `--focus`. A `pane.place`
  refusal ends the terminal and exits 1, unless the program already ended, which is no refusal. With no app, the terminal runs until an app attaches and
  places it, and `--focus` prints "zen: ZenTerm is not running on this Mac, so nothing was
  focused." on standard error and exits 0.
- `--machine <name>` starts it on a machine this machine's server has added, by its name in
  `zen machine ls`, with `terminal.run`'s `on`, and the answer's `address` carries the machine,
  `air/t7`. Its `pane` is the token an app here placed it under, and absent when none did, since
  only the address names a terminal on another machine. A `pane.place` refusal leaves it running,
  for an app to place by its labels once that machine's layout reaches it. A name the server has not added is `not_found`, and a machine that is not connected
  is `refused`. The caller's terminal is its parent there too, so `zen wait` on it answers, and
  its notes reach the caller. It runs in that machine's own login shell and integration, with none
  of this Mac's `ZEN_` variables. `--cwd` takes a folder there starting with `/` or `~/`; without
  it, the run starts in the caller's folder when a workspace there holds it, else in that
  machine's home. A run that would open a float here, a helper from an agent's pane or one with
  `--float`, opens as a float in the caller's tab, labeled with the caller's `zen.tab` and
  `zen.workspace`, wherever that tab's workspace lives. Any other run opens in a new tab of the
  workspace in that machine's layout document whose folder holds the run's folder, the deepest
  first, else in a new workspace at that folder (`zen.place` `workspace`, with `zen.opened-from` as
  `zen workspace new` labels it), never one configured for another folder. With no folder there, when the machine reports no home, it carries no
  placement labels, runs unshown, answers `"unshown":true`, and prints "zen: air reports no home
  folder, so the pane runs there unshown." on standard error. With `--wait`, the answer is the
  wait's, and only standard error says so. The terminal carries no `zen.pane`, so each app that
  places it gives it a token of its own. `--replace` closes a pane on another machine through the
  server, since it may run unshown here. `--split` and `--pane` with `--machine` are a
  `bad_request`.
- `--wait` sends `terminal.wait` on the new terminal from its start, with `--timeout` and
  `--output`, and prints the answer as `zen wait` does. While the launch task is pending, the wait
  follows it and does not answer on the program's startup report. The answer's `pane` carries
  `first_task`. With `--keep`, and without `--output`, the wait ends when the terminal's own
  shell is in front and its program never sent an OSC 7501 report: `zen` prints the run's answer, with `--pretty` as
  `pane` and `first task` lines, then why on stderr, and exits 1. The pane stays open. The server does not report a kept `nu` pane with
  its shell integration as at its shell, so that wait ends on its timeout. On `exited` without `--keep`, `outputFile` is the path of the terminal's last
  2,000 lines, saved in `~/Library/Caches/ZenTerm/run-output` and readable only by the user. When
  earlier output was cut, the file's first line says so. The 64 most recent files are kept.

### `zen pane split`, `zen tab new` and `zen workspace new`

Each starts its terminal on this machine's ZenTerm Server with `terminal.run`, whether or not the
app runs, and places it as `zen pane run` does: `pane.place` with `--focus` while the app answers,
whose refusal ends the terminal and exits 1, and otherwise a terminal an app places when it
attaches.

- The terminal runs the shell `zen pane run` starts, with the same environment, or `--cmd` in it,
  dropping to the shell when the command exits. The server restarts the shell when the terminal is
  lost. A split takes the environment its tab's workspace config gives, and a tab its workspace's.
  It records no parent. With no app, it starts with no workspace config's environment, which only
  the app reads.
- `zen pane split` labels `zen.place` `right:<address>` or `down:<address>`, with the pane's
  `zen.tab` and `zen.workspace`. It splits `--pane`, else the caller's pane, and outside a pane
  without `--pane` it is a `bad_request`. While the app answers it first asks `pane.can_split`. It
  starts in `zen`'s folder beside the caller's pane, else in the folder the pane last reported, and
  an inherited folder that no longer exists starts where its worktree came from. It prints
  `{"address":"t8","pane":32}`.
- `zen tab new` labels `zen.place` `tab`, with a new `zen.tab` key and the workspace's
  `zen.workspace`. The workspace is `--workspace`, else the caller's, else the key window's active
  one. While the app answers, `--workspace` goes to `workspace.open` first, so a configured
  workspace that is closed opens. With no app, a layout document holds it, or it is one
  `zen workspace new` made that no app has opened yet, and a name that matches more than one of
  them is `ambiguous`. Outside a pane `--workspace` is needed. It starts in `--cwd`, else in `zen`'s folder
  when the caller is in that workspace, else in the home folder. It prints
  `{"address":"t7","pane":31,"tab":"w1.t14"}`, and with no app the tab's key as `tab`.
- `zen workspace new` labels `zen.place` `workspace`, with new `zen.workspace` and `zen.tab` keys,
  `--title`, trimmed, as `zen.title`, and as `zen.opened-from` the key of the workspace the app
  shows the caller's pane in, or that pane's `zen.workspace` with no app. The adopting app opens an unconfigured workspace, in the window holding the
  workspace `zen.opened-from` names or else the key window, at the terminal's folder, its argument
  or the home folder, named `--title` or as a new workspace in the app is named. It prints the
  workspace as `workspace.open` does, with no `window` while no app shows it.
- A split beside another machine's pane, or a tab in its workspace, starts there, as `zen pane run
  --machine` does: that machine's login shell, a split in the pane's folder there and a tab in
  `--cwd`, a folder there that starts with `/` or `~/`, or else that machine's home, with none of
  this machine's `ZEN_` variables and no token. A split's `zen.place` names the pane's address on
  that machine. zen prints its `address`, beside `pane` once an app here places it. On a machine
  that is not connected, it is refused: "air is not connected, so its workspaces can't change."
- With no app, `zen list` shows a `workspace` terminal no document holds as its own workspace,
  titled by `zen.title` or its folder's name, with the tabs `zen tab new` opened in it.

### With no app running

`zen list`, `zen pane close`, `zen tab close`, `zen workspace close`, `zen tab rename` and
`zen workspace rename` go to the app while one answers on the socket, and otherwise to this
machine's ZenTerm Server: the pane's own server inside a pane (`$HC_SESSION`, with
`$HC_TERMINAL_ID` as the caller), else the server of the ZenTerm build `zen` ships in. `zen`
never restarts that server.

- `zen list` lists the layout document of this machine and each connected machine, in that
  order, in one window. A tab's `id` is its key, and its `title` is the name it was given, else
  its first pane's title, else that pane's folder name. A pane with a terminal is listed from
  `terminal.list`; one without has its folder and the name its document records. A pane on
  another machine has no `token`, since its token is another app's. Each machine whose document
  can't be read, offline or unreadable, is named on standard error.
- A close ends the terminals with `terminal.kill`, naming the caller: the pane's, or every terminal its tab or
  workspace holds in the machine's layout document or labels `zen.tab` or `zen.workspace`
  with, and the helpers that close with them. A pane that is its tab's last closes the tab, and a
  tab whose panes the close ends closes with its drawers and floats. It first removes their panes
  from the layout document as a rename writes it, and a closed tab or workspace by its key,
  writing the closed tab's or workspace's document last. A tab left with no pane goes, and a
  workspace left with no tab. The caller's own pane ends last. A layout document another server
  store wrote names no terminal here. It is `refused` in the words above when any of them runs something other than its
  shell, except a helper its own parent closes, or when it is the last tab or workspace that the
  layout documents of this machine and each connected machine hold, the window the app would
  show. A drawer is not closed. A tool float is named by its title. A close is also `refused`, before it
  ends anything, when a machine it touches has a layout document it can't read, or when the
  closed tab or workspace gained or lost a pane since `zen` read it.
- A close also counts the helpers on a machine that is not connected, which `terminal.list`
  leaves out: `zen` reads them as last seen from the `events.subscribe` snapshot. Such a helper
  is refused while busy as any other is, and leaves the layout document with its parent. Its
  machine refuses its `terminal.kill`, which `zen` passes over as the app does. It ends once that
  machine connects again, when the server sends it the parent's exit. A refused kill of any other
  terminal fails the close.
- A rename writes the name into the layout document of the machine that holds the workspace,
  at the version it read. When another writer moved the document first, `zen` reads it again
  and writes only the name, at most 6 times. A document a newer ZenTerm wrote is `refused`, as is
  a tab or workspace no readable document holds while one can't be read.
- A pane is its token, by the `zen.pane` label of a terminal on this machine, a name, which
  reaches the caller's own pane of that name first, or a terminal address. A name that is
  another pane's terminal address is `ambiguous`, naming both. A helper is the terminal whose
  `zen.parent` label names the pane's address: bare on the helper's machine, else its server's id
  and its terminal. A tab is the caller's, or a tab key from the
  layout document; a `w1.t3` address needs the app and exits 3. A workspace is a folder, the
  name it was given or the name it opened with, matched against the layout documents of this
  machine and each connected machine.
- A close of a pane addressed on a machine that is not connected, `air/t7`, is refused with
  "<machine> is not connected, so its workspaces can't change." Its layout document can't be
  read, so a tab or workspace no readable document holds gets the same refusal, naming every
  machine that is not connected, and is `not_found` only when every machine is connected.
- With no server running, `zen` starts this machine's, as the app would. A server it can't
  start exits 3.
