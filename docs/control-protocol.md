# Control protocol

How to drive a running ZenTerm from your own code. `zen` speaks this protocol to the app, and [the last section](#zen) says what `zen` adds to it.

This page describes the Mac app. The Linux app speaks the same protocol, and [one list](#where-the-linux-app-differs) says where it differs. The message types are in `cli/Sources/ControlProtocol` for Swift and in `zenterm_core::control` for Rust.

## Transport

- **One Unix stream socket per running app.** It is `control.<flavor>.sock` in `~/Library/Application Support/ZenTerm` on a Mac. On Linux it is in `$XDG_RUNTIME_DIR/zen-term`, or in `/tmp/zen-term-<uid>` when that variable is unset, empty or relative.
- **The path survives a relaunch.** On a Mac `<flavor>` is `app` for ZenTerm.app, `dev-app` for ZenTerm Dev.app and `build-<8 hex>` for a bare build. On Linux it is `app`, or `session-<name>` for a named server session. A second instance of a running flavor listens on `control.<pid>.sock`.
- **One JSON object per line,** in UTF-8, each way. A connection may send any number of requests. Responses come in request order and carry the request's `id`.
- A line longer than 64 KiB gets `bad_request`, and the connection closes. So does a connection that sends nothing for 30 seconds.
- A line that is not a valid request gets an error response, and the connection stays open.
- The app answers within 5 minutes. `ssh.askpass` may take 10 minutes and 5 seconds, and `page.wait` its `timeout` and 5 seconds.

## Security

The socket file is `0600` in a `0700` folder. The app closes, unread, any connection from another user. The server is on whenever the app runs.

**Any process of the same user can send any command and claim any `caller.pane`.** The caller rules below stop mistakes, not an attacker. `ssh.askpass` is the one command whose answer is a secret, so it needs a random token that only that login's environment holds. The app never logs its question or answer.

**Who can use a page:**

- A caller with no agent in its pane or above it can use every page.
- An agent can use only pages that its pane, or a pane below it, opened in that agent's session. Any other page is `not_found`. This covers `page.navigate`, `page.read`, `page.eval`, `page.console`, `page.wait`, `page.resize`, `pane.snapshot` and `pane.close`.
- Nobody reads a page float. While one is open, `page.read`, `page.eval` and `pane.snapshot` on it are `refused`, and so is `pane.snapshot` on any other pane of its tab.

**Website data:** pages a person opens on this Mac share WebKit's default store. Pages a person opens on another machine have a store per machine, and so do an agent's pages. A restored pane reopens its store.

**Requests from another machine:** ZenTerm Server relays them with `caller.terminal`, that terminal's address on this machine's server. Any process there can send one, so it reaches only the pane that shows the terminal and the pages that pane opened on its machine. It may send `page.open` and the commands listed above. Any other command is `refused`, and another pane's page is `not_found`. Its `page.open` needs a tab of its own machine, and replaces a drawer's or Scratch's page only when that pane opened it, even with `force`.

**Served folders:** a folder is served on `127.0.0.1`, where any process or browser page on the machine can connect. The first path segment of its URL is a random token, and anyone who holds the URL can read every file below the folder while it is served. A request answers 404 without the token, with a `Host` other than `127.0.0.1` or `localhost` and the port, or for a path outside the folder, links included.

**Forwards:** a page on another machine loads through a port on this Mac's localhost. Any user of this Mac can reach that machine's port while the forward is up. It carries only a loopback port that somebody loaded in a page.

## Discovery

Every pane, drawer and float pane on the app's machine gets these:

| Variable | Value |
| --- | --- |
| `ZEN_CONTROL_SOCK` | the path of this app's control socket |
| `ZEN_PANE` | this pane's token |
| `HC_TERMINAL_ID` | the terminal's ID on ZenTerm Server, for a terminal the server runs |

- Tool floats and panes on another machine get neither `ZEN_` variable.
- A pane that reattaches to its program after a relaunch keeps its token. Any other shell from before the relaunch holds a token no pane has.
- **To find an app without the variables,** list `control.*.sock` in the folder above, skip a socket another user owns, and connect to each. One that accepts is running.
- A machine login's ssh gets `SSH_ASKPASS`, `ZEN_ASKPASS_TOKEN` and `ZEN_CONTROL_SOCK`. No pane gets the first two.

## Requests

```json
{"v":1,"id":1,"cmd":"tab.select","args":{"tab":"w1.t3"},"caller":{"pane":31}}
```

| Field | Holds |
| --- | --- |
| `v` | the protocol version, `1`. Required |
| `id` | an integer, echoed on the response. Required |
| `cmd` | the command. Required |
| `args` | the command's arguments. Absent or `null` means none. A field of the wrong type is a `bad_request` |
| `caller.pane` | the client's `$ZEN_PANE`, when it runs in a pane |
| `caller.cwd` | the client's folder, absolute, sent with `caller.pane` |
| `caller.terminal` | set only by ZenTerm Server, on a request it relays from another machine |

Unknown fields are ignored, in `args` too.

## Responses

```json
{"v":1,"id":1,"ok":true,"result":{...}}
{"v":1,"id":2,"ok":false,"error":{"code":"unknown_command","message":"There is no command named tab.explode."}}
```

`v` is the version the app speaks. `id` is `null` when the request had no integer `id` to read. A command with nothing to return answers `{}`.

| Code | When |
| --- | --- |
| `bad_request` | not a JSON object, or a field is missing, of the wrong type or not allowed with another |
| `unknown_command` | `cmd` names no command |
| `unsupported_version` | `v` is newer than the app speaks |
| `not_found` | a target names nothing that exists |
| `ambiguous` | a target names more than one thing |
| `refused` | the command would end running work, does not apply to its target, or was given the name of a pane the caller didn't start. It has `details` when `force` would go ahead |
| `failed` | the app could not do it |
| `not_shown` | no pane shows the relayed `caller.terminal` |

A `refused` close says what `force` would end:

```json
{"code":"refused","message":"Closing tab w1.t3 would stop npm run dev.",
 "details":{"closesWindow":false,"floats":[],"panes":[{"token":31,"title":"npm run dev","cwd":"/Users/me/app","busy":true}]}}
```

- `panes` are the running panes and drawers, and the running children that would close with them, in the shape `view` gives.
- `floats` are the titles of running tool floats.
- `closesWindow` is true when the close would take any window with it.
- `zen worktree remove` adds `files`, the uncommitted and untracked files, and `lostCommits`, the number of commits that no branch or other worktree holds.

## Addressing

| Thing | Address |
| --- | --- |
| Pane | its terminal address, `"t7"` or `"air/t7"` on another machine, its name, `"review"`, or its token, `31` |
| Tab | `w<window>.t<tab>`, such as `w1.t14`. Tab numbers repeat across windows |
| Workspace | its folder as an absolute path, or its title |
| Window | `w<window>` |

**Panes:**

- **Use the terminal address when a pane has one.** It survives an app relaunch for as long as the server keeps the terminal. A page has none, so use its token.
- A token is unique across the app and never reused. A string of digits is read as a token.
- A name reaches the caller's own pane of that name first, then the one open pane with that name. More than one is `ambiguous`. So is a name that two of the caller's own open panes have, and the message gives both addresses.
- **`zen pane close`, `send`, `keys` and `interrupt` find by name only a pane the caller started,** and so does `pane.close`. A name that only other panes have is `refused`, and the message gives their addresses. This holds with an app and without one.
- **For every other command, a name can reach a pane the caller didn't start.** Once the caller's own pane of that name has exited, the name goes to another parent's open pane that has it. With none open, `zen pane read`, `zen pane get` and `zen wait` answer for one that ended. The terminal address always means one pane.
- A string that is one pane's name and another's terminal address is `ambiguous`.

**Workspaces:**

- A title is the current one, so the old title is `not_found` after a rename. `workspace.open` still finds a renamed workspace of the config file through its folder.
- A folder names a workspace on the app's own machine, never one on another machine. A link to it matches, and so does another spelling of its case where the disk ignores case. An exact spelling wins.

Names are kept on one line: each run of line breaks and control characters becomes a space.

**With no target, a command acts on the caller:** its pane, tab or workspace. Without a caller it acts on the key window, or the frontmost terminal window when none is key. A `caller.pane` that names no pane is `not_found`.

**A close never falls back to the key window.** `workspace.close`, `tab.close` and `pane.close` with no target and no caller are a `bad_request`, with `force` too. So is a `page.open` that would replace what a drawer or Scratch holds. An `action` such as `close_tab` takes no target, so it does act on the key window.

**Without `focus`, nothing on screen moves.** A new tab opens behind the active one, and no card, confirmation or float closes. `focus` shows what was opened and brings its window forward. `workspace.switch`, `tab.select` and `pane.focus` always move the screen.

## Commands

Each heading is a `cmd`. An argument is optional unless marked required.

### `view`

`args`: `pane`.

Every window, its workspaces in sidebar order, their tabs in order, and each tab's panes: the split panes, then the drawers, then the float panes. With `pane` it answers only the window, workspace and tab that hold that pane, and that pane alone. The app answers this from memory. The saved layout can be 5 seconds behind.

```json
{"server":{"executable":"/Applications/ZenTerm.app/...","session":"..."},
 "windows":[{"id":"w1","key":true,"workspaces":[{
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
    {"address":"t9","token":34,"title":"claude","busy":true,"name":"review","parent_address":"t7","parent":31}]}]}]}]}
```

A field is absent when it has no value.

| Field | Holds |
| --- | --- |
| `server` | the app's ZenTerm Server. `session` is absent for the default one |
| `key`, on a window | `true` for the key window |
| `key`, on a workspace or tab | the UUID the saved layout knows it by |
| `title`, on a workspace | its current name: a rename, else the config file's title, else the name it opened with |
| `folder` | the workspace's folder, on its own machine |
| `machine` | the other machine a workspace runs on |
| `worktree` | for a workspace opened from a worktree. `parent` is the folder of the workspace it belongs to |
| `environment` | on a tab, the variables its workspace's config gives a pane it opens |
| `size` | a tab's canvas, the area its split panes share, in points. Absent when a drawer fills it in Focus Mode |

| Field of a pane | Holds |
| --- | --- |
| `token`, `address` | the ways to name it. A page has no `address` |
| `title` | what the program last set, else the command that started the pane |
| `name`, `parent`, `parent_address` | for a pane another pane started. The parent's fields go when it closes |
| `cwd` | its folder, when known |
| `busy` | whether a program is running in it |
| `process` | the foreground program. `pid` is its process group on the terminal's machine, and `program` the name it was run as |
| `agent` | for a pane that runs an agent. `state` is `working`, `waiting` or `idle`. On the Mac, an agent with only background commands left is `waiting` or `idle` while `agent.status` still says `working` |
| `agent.status` | the agent's own OSC 7501 word: `idle`, `working`, `done`, `blocked` or `error`. `kind` joins `blocked`: `permission`, `question` or `auth`. `msg` and `title` are the report's text |
| `drawer` | `bottom` or `right`. A drawer is listed from its first opening until it closes |
| `float` | `true` for a pane its tab shows in a float. It closes with its tab, its parent, and the agent above it |
| `tab_named` | `true` when somebody named the pane's tab, so its title no longer follows its panes |
| `bounds` | its frame in points from the top left: in the tab's canvas for a split pane, and in the window for a drawer, Scratch or float, which also carry `bounds_in: "window"`. Absent for a pane that is not drawn: a hidden drawer, Scratch or float, any of those in a tab that is not showing, and every pane but one in Focus Mode. A page float never has it |
| `kind` | `page` for a web page. It has a `url`, and no `address`, `cwd`, `process` or `agent` |
| `file` | the file or folder a page shows, on its tab's machine |
| `viewport` | the `width` and `height` a page lays out at, when that is not its pane's size |

### `workspace.open`

`args`: `workspace` (required), `focus`.

Answers the workspace if any window has it open. Otherwise it opens the entry of the workspaces file with that folder or title, in the caller's window. With neither it is `not_found`.

```json
{"window":"w1","workspace":{"title":"zen-term","folder":"/Users/me/src/zen-term","configured":true,"active":false,"tabs":[...]}}
```

`workspace` is in the shape `view` gives.

### `workspace.switch`

`args`: `workspace`. Shows it in its window.

### `workspace.rename`

`args`: `workspace`, `title` (required). Names it for this session, and never writes the workspaces file. An empty `title` gives back the name it had.

### `workspace.move`

`args`: `workspace`, `step` (required, not 0). Moves it that many places down its machine's section of the sidebar, or up when negative, and stops at the end. Its worktrees move with it. A worktree moves only among its workspace's worktrees. `refused` at that end already, or when its machine is not connected.

Answers the machine's workspaces in their new order. `machine` is absent for the app's own machine.

```json
{"window":"w1","workspaces":[{"title":"api","folder":"/Users/me/src/api"},
  {"title":"fix","folder":"/Users/me/src/zen-term-fix","worktree":{"name":"fix","parent":"/Users/me/src/zen-term"}}]}
```

### `workspace.close`

`args`: `workspace`, `force`. Closes its tabs. `refused` without `force` when anything in it runs, or when it is its window's last workspace.

### `tab.select`

`args`: `tab`. Shows it, and its workspace.

### `tab.move`

`args`: `tab`, one of `step` (not 0) or `workspace`, and `focus`.

`step` moves it right in its tab bar, or left when negative, and stops at the end. `workspace` moves it to the end of that workspace's tabs, in the same window and on the same machine. The tab keeps its address and its running programs. A workspace that loses its last tab closes. `refused` when it is already there, when the workspace is in another window or on another machine, or when its machine is not connected.

```json
{"window":"w1","workspace":"api","folder":"/Users/me/src/api",
  "tabs":[{"id":"w1.t1","title":"api"},{"id":"w1.t3","title":"tests"}]}
```

### `tab.rename`

`args`: `tab`, `title` (required). An empty `title` gives back the one its program sets.

### `tab.close`

`args`: `tab`, `force`. `refused` without `force` when anything in it runs, or when it is its window's last tab.

### `pane.can_split`

`args`: `pane`, `dir` (required, `right` or `down`).

Answers `{}` when the pane can split that way, and opens nothing. A drawer or a float is a `bad_request`. `refused` in Focus Mode, and `failed` when the pane is too small.

### `pane.drawer` and `pane.scratch`

`args`: `tab` or `workspace`, `cwd`, `command`, `focus`. `pane.drawer` also needs `edge`, `bottom` or `right`.

Starts the drawer or Scratch of the tab, of the workspace's active tab, or of the caller's tab. It starts hidden, on the tab's machine and in the tab's folder unless `cwd` names one. `command` is a shell line. Without it, an empty drawer starts its configured command or a shell, and Scratch a shell.

One that already exists keeps running, and the answer names it. With a `command` it is `refused` instead, and so is one that holds a page.

```json
{"address":"t7","pane":31}
```

### `pane.focus`

`args`: `pane`. Shows its tab and focuses it, and opens its drawer or Scratch.

### `pane.close`

`args`: `pane`, `force`, `dry_run`.

`refused` without `force` when the pane runs something. A pane may close a child it started without `force`. The last pane of a tab closes the tab, by the rules of `tab.close`. A drawer's terminal is not closed, and a drawer's page is. `dry_run` answers as the close would and closes nothing.

**A pane takes its children with it, however it closes,** and they take theirs. A close that would end a running child is refused, and `details` lists the child. These are the exceptions:

- A pane that outlives its parent stays open, and then has no `parent`.
- A float also closes when the last agent above it exits or closes. That exit is not refused. Any other pane stays open when an agent quits and leaves its pane open.

### `pane.place`

`args`: `pane` (required), `focus`.

Shows a terminal that runs on the app's server and that no window shows yet, where the terminal's own labels say. `pane` must be a terminal address. `refused` when no window can show it. `ServerLabel` in `cli/Sources/ServerKit` lists the labels.

```json
{"pane":34}
```

### `pane.snapshot`

`args`: `pane` (required), `path`, `selector`.

Writes a PNG of the pane as it shows, header included, at the screen's scale. It goes to `path`, which must be absolute, or to a new file in `Caches/ZenTerm/snapshots`, which keeps the newest 64.

```json
{"address":"t7","capture":"window","pane":55,"path":"/Users/me/Library/Caches/ZenTerm/snapshots/55-1797057879000.png","width":1100,"height":2200,"scale":2}
```

`width / scale` is the width in points.

- **`capture` is `page` when the image is drawn from the page and not the window,** whole and without the header. That happens for a page with a `viewport`, in a tab or drawer that is not showing, or while the screen is locked.
- A terminal is `refused` in a tab that is not showing or while the screen is locked. So is any pane a float covers.
- A page whose load failed is `failed`, and so is one in a drawer that has not opened since the app launched.
- **`selector` captures the first element it matches,** always as `page`. It scrolls the element into view and then scrolls back. A bad selector is a `bad_request`. A terminal, no match, an element with no size and one larger than the viewport are `refused`. It does not look inside iframes or shadow roots.
- A relayed caller can't read this Mac's files, so its answer also has `png`, in base64, and its `path` is ignored.

### `pane.resize`

`args`: `pane`, and one of `width` or `height`. A number is a fraction of the tab's canvas, above 0 and at most 1. A string such as `"440pt"` is points.

Moves the nearest divider on that axis, as far as the other panes allow, and answers the size it reached. Focus stays where it is. A drawer or a float is a `bad_request`. `refused` in Focus Mode, and `failed` when no divider is on that axis.

```json
{"address":"t7","pane":55,"bounds":{"x":1554,"y":0,"width":518,"height":1180}}
```

### `pane.move`

`args`: `pane`, `focus`, and exactly one of the places below. The pane keeps its program, token and address, and focus stays where it is unless `focus` is true.

| Argument | Where the pane goes |
| --- | --- |
| `toward`: `left`, `right`, `up` or `down` | one step in its tab's layout. It trades places with the pane beside it, joins the row or column beside it, or leaves its own |
| `beside`: a pane, with `side` | that half of the pane named |
| `between`: two panes | the divider between them. They must be neighbors in one row or column |
| `swap`: a pane | trades places with that pane of the same tab |
| `layout_edge`: a side | that edge of the layout, at full height or width |
| `tab`: a tab | the end of that tab's layout |
| `new_tab`: `true` | a new tab, in its own workspace or the one `workspace` names |
| `edge`: `bottom` or `right` | that drawer, which shows |
| `scratch`: `true` | Scratch, which stays hidden without `focus` |
| `float`: `true` | a float of the agent that started it, hidden without `focus`. It then closes with that agent |

`tab` can also go with `layout_edge`, `edge` or `scratch`, to name another tab's.

Answers the layout of the tab the pane is now in. `panes` lists the tiled ones only.

```json
{"tab":"w1.t3","size":{"width":1200,"height":800},
  "panes":[{"address":"t8","pane":56,"bounds":{"x":0,"y":0,"width":596,"height":800}},
    {"address":"t7","pane":55,"bounds":{"x":604,"y":0,"width":596,"height":800}}]}
```

- **A pane already in the drawer or Scratch swaps.** It takes the place the moved pane left.
- **A tab left with no tiled pane closes,** and a workspace left with no tab. When that would stop a running program, a new shell takes the pane's place and the tab stays. A tab's only pane sent to its own drawer or Scratch also leaves a shell.
- Its float panes go with it. A page it floated stays.
- `bad_request`: a float pane, a page with `float`, a pane in a drawer or Scratch with `toward` or `swap`, or a `beside`, `between` or `swap` pane that is not tiled.
- `refused`: already there, `between` panes that are not neighbors, a `swap` pane in another tab, in Focus Mode, in another window or on another machine, or its machine is not connected. A move to Scratch works in Focus Mode. `float` is also refused when no agent started the pane or that agent has gone, and when the server is too old, which the message says.
- `failed`: the layout would put a pane below its smallest size, or the terminal's server did not answer. After a failed `float`, the message says so if the pane may now end with its parent.

### `pane.arrange`

`args`: `pane`, `arrangement` (required), `focus`. Answers and refuses as `pane.move` does. `refused` when the pane has no row or column to change.

| `arrangement` | Does |
| --- | --- |
| `flip_vertical` | reverses the nearest column that holds the pane |
| `flip_horizontal` | reverses the nearest row that holds the pane |
| `equalize` | gives each member of the pane's own row or column the same share |
| `equalize_all` | does that for every row and column in the tab |

### `pane.dock`

`args`: `pane`, `focus`. Turns an agent's float into a tiled pane at the end of its tab's layout. It keeps its program, address, token and parent, and now outlives its parent. `pane.move` with `float` turns it back.

Anything but an agent's float is a `bad_request`. `refused` in Focus Mode, when the tab has no room, when the float runs on another machine than its workspace, or when the server is too old. `failed` when the server did not answer. The message says so if the float may now outlive its parent.

```json
{"address":"t9","pane":61,"bounds":{"x":1040,"y":0,"width":512,"height":1180}}
```

### `page.open`

`args`: `address` (required), `pane`, `dir`, `new_tab`, `drawer`, `scratch`, `float`, `force`, `name`, `focus`, `wait_for`, `width`, `height`, `viewport`, `outlive_parent`.

Opens a page and loads `address`: a URL with a scheme, a file that exists, a host, or else a web search for the text. A loopback host loads over http and any other over https. A relative file is read from `caller.cwd`. An empty address, one with a control character and a web URL with no host are a `bad_request`.

**Where it opens.** `pane` is the caller's unless given.

| Argument | Where |
| --- | --- |
| none, or `new_tab` | a tab behind the active one, in `pane`'s workspace |
| `dir`: `right` or `down` | beside `pane`. A drawer, Scratch or float can't be split and is `refused` |
| `drawer`: `right` or `bottom` | that drawer of `pane`'s tab, which opens without taking focus |
| `scratch`: `true` | Scratch of `pane`'s tab, hidden without `focus` |
| `float`: `true` | a float over `pane`'s tab, shown at once, for a page a person acts on, such as a login |

Arguments that don't go together are a `bad_request`. `drawer`, `scratch` and `float` each take no other place and no size.

- `width` needs `dir` `right`, and `height` needs `dir` `down`. They take what `pane.resize` takes, and the answer then has `bounds`. In Focus Mode they are `refused`.
- `viewport` needs a new tab. It is a size such as `"390x844"`, each side from 1 to 8192, or `"fill"`. See [`page.resize`](#pageresize).
- `float` takes no `outlive_parent` and no `wait_for`.

**A page's life.** The caller is its `parent`, and it closes with that parent unless `outlive_parent` is true. A drawer's or Scratch's page closes with its tab either way. So does a float, which the person can also close.

**A drawer or Scratch that holds something:**

- A page that shares the caller's website data loads `address`, keeps its token and takes the new `name` and `parent`. When a caller with no agent opens over an agent's page, a new page with a new token takes its place.
- An idle shell closes. A running program is `refused` unless `force` is true.
- The caller's own drawer is `refused`, even with `force`. So is a page in the caller's tab that the caller can't use. One in another tab is `not_found`.

**A file loads over http, never as a `file:` URL.** ZenTerm Server serves its folder, so `fetch` and module scripts work. The answer's `url` is that http URL. A folder loads its `index.html`. The page reloads when a file it has requested changes, and a change to any other file reloads nothing. A `.md` or `.markdown` file renders in the app's theme.

**A page belongs to the machine of its tab.** In a tab on another machine, a loopback address and a file path are that machine's, and both load through a forward. A path there can't start with `~`. A machine added with a command has no forward, so its load answers an `error`.

The answer comes once the load settles, in about 15 seconds at most:

```json
{"pane":41,"url":"http://localhost:3000/","title":"My app","status":200}
```

- `status` is the HTTP status. A 404 is a page that loaded, so read `status` to tell. It is absent for a page not loaded over http.
- **`error` says why a load failed,** beside `pane` so you can close it.
- **`wait_for` holds the answer until the page's visible text contains it,** for 15 seconds more. Past that the answer has an `error`.

### `page.navigate`

`args`: `pane` (required), one of `address` or `navigation` (`back`, `forward` or `reload`), and `wait_for`.

Loads `address`, or moves through the page's history. Answers as `page.open` does. The page keeps its `viewport`. `refused` for `wait_for` on a float, and for `back` or `forward` with nowhere to go.

### `page.resize`

`args`: `pane` and `viewport`, both required.

Sets the size in points that the page lays out at, without a reload. No pane moves. `"fill"` goes back to the pane's size, and its answer has no `viewport`.

```json
{"pane":41,"viewport":{"width":768,"height":1024}}
```

- A page larger than its pane is drawn smaller so all of it shows. The size goes with the page when it moves, and a relaunch forgets it.
- It sets a size and does not emulate a phone. The page keeps a desktop user agent and a fine pointer.
- A page that does not report the new size within 2 seconds is `failed` and keeps it. A page float is `refused`.

### `page.read`

`args`: `pane` (required), `links`.

Answers as `page.open` does, with the page's visible text:

```json
{"pane":41,"url":"http://localhost:3000/","title":"My app","text":"…",
 "links":[{"text":"Docs","url":"http://localhost:3000/docs"}],
 "downloads":[{"path":"/Users/me/Downloads/app 2.dmg","state":"done"}],
 "overflow":{"document":1029,"viewport":1000}}
```

- `links` comes only with `links: true`: each link that is drawn, scrolled out of view or not, in document order. Only `http`, `https` and `file` links are listed.
- `downloads` lists what the page has downloaded, oldest first. `state` is `in_progress`, `done` or `failed`, and a failed one has an `error`. A person confirms each download the page asks for, and it saves to `~/Downloads`.
- `overflow` is there when the page is wider than its viewport, in CSS pixels.
- A page whose load failed answers the `error`, with no `text`.
- A page that does not answer within 10 seconds is `refused`, as when a script holds it in a loop. A reload frees it.

### `page.eval`

`args`: `pane` (required), `script` (required), `animate`.

Runs `script` as the body of an async function in the page's own world, once the load settles, and answers what it returns:

```json
{"pane":41,"value":{"width":1280}}
```

`value` is `null` when it returns nothing. It is `refused`, with the reason, when the page did not load or the script throws, returns something `JSON.stringify` can't encode, takes more than 10 seconds or is cut off by another load. The request line's 64 KiB limits the script.

**A page that nothing shows gets no animation frames.** `animate: true` runs them for this call, shows nothing on screen, and adds `animated: true` to the answer. It is `refused` when ZenTerm's window can't be seen or the page gets no frame within 2 seconds. When the window is hidden partway, `animated` is `false` and `error` says why.

### `page.wait`

`args`: `pane` (required), `url`, `exact_path`, `timeout`.

Holds its answer for `timeout` seconds, 90 by default and 600 at most.

- **With `url`,** it answers once the page goes to a URL that contains it. One the page went to before the wait counts, and so do a redirect and a URL whose scheme the page can't load. With `exact_path: true`, `url` must be the whole path.
- **Without `url`,** it waits for the page to call `window.zen.send(value)`. Only the page's `parent` can, and any other caller is `refused`.

```json
{"reason":"url","url":"http://localhost:8765/callback?code=4f2a","pane":{"token":41,"kind":"page",…}}
{"reason":"message","value":{"choice":"a"},"pane":{"token":41,"kind":"page",…}}
```

`reason` is `closed` when the page closes first, or when the page gets a new parent, and `timeout` when the time runs out.

**`window.zen.send(value)` is there for a served folder or a loopback host,** on the main frame only. It returns a promise. That rejects when `value` can't be JSON, is over 16 KiB or contains `<zen` or `</zen`. When nobody waits, the app types the value into the parent's agent as `<zen from="41 name">…</zen>`. The promise rejects when the parent has closed, is at a shell, is waiting on a person or has no server terminal.

### `page.console`

`args`: `pane` (required), `after`.

Answers at once with the page's warnings, errors, uncaught exceptions and failed loads, oldest first. `after` leaves out the entries up to that `seq`.

```json
{"pane":41,"entries":[{"seq":3,"kind":"load","text":"img did not load","source":"http://localhost:3000/logo.png"},{"seq":4,"kind":"exception","text":"TypeError: x is undefined","source":"http://localhost:3000/app.js:12"}]}
```

`kind` is `warning`, `error`, `exception` or `load`. The page keeps its last 200 entries across loads. Only the main frame's are kept. A failed `fetch` is not an entry unless the page logs it.

### `worktree.open`

`args`: `path` and `workspace`, both absolute folders and required, and `focus`.

Opens a workspace on the worktree at `path`, nested under the workspace whose folder is `workspace`. One that is already open is answered as it is. `not_found` when the workspaces file has no such `workspace`, or git does not list `path` as its worktree. `failed` while the app removes that worktree.

```json
{"window":"w1","workspace":{...}}
```

### `worktree.close`

`args`: `path` (required, absolute), `dry_run`.

Closes every tab open in the worktree, in any window, and answers once they close. `dry_run` closes nothing, and is `refused` with `details` when closing them would stop running work or close a window. `failed` while the app removes that worktree.

### `action`

`args`: `name` (required).

Runs a keymap action by its config name, such as `toggle_sidebar`, as its shortcut would. It also takes the other names a `keybind` line takes, such as `toggle_zoom` for `toggle_focus_mode`. With a card or a confirmation open it does what the shortcut does there, which can be nothing. `toggle_float:<id>` takes a configured float's id. An unknown name is `not_found`, and the message lists every action.

### `shortcut`

`args`: `name` (required), as `action` takes it.

Answers the shortcut the app shows for an action, or `null` when it has none. `name` is the action's main name, even when you sent another:

```json
{"name":"toggle_sidebar","shortcut":"⌘⌃S"}
```

### `ssh.askpass`

`args`: `token` and `prompt` (both required), `ssh_pid`.

Asks a person the question a machine login's ssh asks, in that login's card, and answers `{"answer":"<text>"}`. `token` must be the login's `ZEN_ASKPASS_TOKEN`, and any other is `not_found`. A host key question answers `yes` or nothing. `failed` when the login is cancelled or ends, or asks a newer question. Closing the connection withdraws the question.

`ssh_pid` is the process ID of the ssh that asks. When the same ssh asks for the same password or passphrase again, the card says the last answer didn't work.

## Where the Linux app differs

**What it lacks is `refused`:**

- The commands `pane.snapshot`, `page.resize`, `worktree.open`, `worktree.close`, `shortcut` and `ssh.askpass`, and any `action` it does not have yet. The message names it.
- `pane.move` to any place but `toward` and `float`.
- `float`, `width`, `height`, `viewport` and `wait_for` on `page.open`, `wait_for` on `page.navigate`, and `animate` on `page.eval`.
- `page.open` in a workspace on another machine, or from a pane on one.

**What it does another way:**

- **A close does not look for running children.** It checks only the panes it closes itself, and the children that close with them end without a refusal.
- The window's last workspace or tab is `refused` even with `force`, and the answer has no `details`.
- `pane.close` on a page in a drawer is a `bad_request`, as it is for a terminal there.
- `workspace.open` finds only a workspace that is open. One that is only in the workspaces file is `not_found`.
- A folder has to be spelled as `view` gives it, apart from `.`, `..` and a trailing slash. A link to it is `not_found`.
- **Every caller's pane is held to an agent's rule for pages,** a shell's too. It can use only pages that it, or a pane below it, opened, and those pages have a store of their own.
- `workspace.move` answers the workspaces of every machine, without `machine` or `worktree`.
- `view` never has `environment`, `worktree`, `file` or `parent_address`, and a drawer, Scratch or float has no `bounds`.
- `page.read` has no `downloads`.

## `zen`

`zen help <command> <verb>` lists every command and option. This section has what the help leaves out: who answers, what is printed, and the exit codes.

### Who answers

| Commands | Answered by |
| --- | --- |
| `zen pane get`, `read`, `send`, `keys`, `interrupt`, `run` and `split`, `zen wait`, `tab new`, `workspace new`, `awake`, `machine ls`, `hello`, `context` and `agy` | this machine's ZenTerm Server, with or without an app |
| `zen list`, and the close and rename commands | the app while one runs, else the server |
| `zen worktree` | `zen` itself, which runs git. `open`, `--open` and `--focus` need the app |
| `zen guide`, `page new`, `page list` and `setup` | `zen` itself |
| everything else, and every command on a page | the app. Exits 3 when none runs |

**Which app:** `--socket`, then `$ZEN_CONTROL_SOCK` when something answers there, then the one app that is running. With several running, `zen` exits 3 and lists them. Inside a pane whose own server can answer, `zen` uses that server instead of guessing.

**Who the caller is:** `$ZEN_PANE` on the inherited socket. On any other socket it is the pane that shows `$HC_TERMINAL_ID`, when the app runs on the same server session. Otherwise there is no caller.

**From another machine,** page commands go through that machine's server to the app that started the pane, unless an app there shows it. `zen pane snapshot` then writes the file on the machine it ran on. `--pane` can't be used with `zen pane open` there.

### Output and exit codes

Answers are JSON on standard output, and errors go to standard error. `--pretty`, `zen pane read` and `zen context` print text. An answer with an `error`, such as a page that did not load, prints in full and exits 1.

| Code | When |
| --- | --- |
| 0 | done |
| 1 | the app or the server answered with an error, or not in time. Most commands wait 10 seconds |
| 2 | wrong arguments |
| 3 | no app or server to reach, or the connection failed |
| 4 | a wait: the program exited with another code than 0 or with none, or the page closed. With `--children`, any child that exited so, even when `reason` is `stopped` |
| 5 | a wait: time ran out |
| 6 | a wait: a message arrived |

A response from a newer protocol than `zen` speaks is refused with exit 1.

### Waiting

`zen wait`, and `--wait` on `zen pane run` and `zen pane send`, print one answer:

| Field | Holds |
| --- | --- |
| `reason` | `stopped`, `exited`, `output`, `message`, `timeout`, `url`, `closed` or `no_children` |
| `pane` | the pane, in the shape `view` gives |
| `exitCode`, `text` | for `exited`, the program's code and its last 40 lines |
| `outputFile` | for a `zen pane run` that exited, a file with its last 2,000 lines. The newest 64 are kept |
| `endedByUser` | `quit` or `close` when a person ended the program |
| `from`, `fromName` | who sent the message. Absent when a person typed it |
| `url`, `value` | what `page.wait` answers |
| `children` | with `--children`, each child with its own `reason`, absent when it had no news |
| `timeoutCapped` | 600, when the timeout asked for was longer |

- **A pane that runs no agent answers when its program exits,** not when a command at its prompt finishes. A `--keep` pane exits 1 with no answer once it is back at its shell, unless `--output` is given.
- **A wait on a pane ends for a message from that pane only.** In Pi, a message from any pane ends it, unless `--target-only` is given.
- A child the caller closed with `zen pane close` is no news.

### Sending to a pane

- **Text from another pane arrives wrapped:** `<zen from="t3 lead" reply="zen pane send --pane t3 --enter">text</zen>`. Text with a `<zen` or `</zen` tag is a `bad_request`, so nobody can fake one.
- **A send waits while a person has unsent text in the pane,** and prints `{"queued":true}`. It arrives on its own, so don't send it again.
- **An agent waiting on a person refuses a send.** A parent can answer its child's `question`. `--force` from an agent's pane reaches a `question` and never a `permission` or an `auth`. `zen` makes this check, not the server.
- Line breaks stay inside one paste when the program supports it, and arrive as Return when it doesn't. Other control characters become spaces.
- **A parent agent gets a note** when a child it ran stops, blocks, works again or exits.

### Starting a program

`zen pane run` prints `{"pane":34,"address":"t7"}`. So does `zen pane split`. `zen tab new` adds `tab`, and `zen workspace new` prints what `workspace.open` answers.

- The command runs in a login shell, with the shell and integration from the config. The pane closes when it exits. `--keep` leaves the shell.
- **With no app, the program runs and its pane opens when an app next starts.** When the app refuses the place, `zen` ends the program and exits 1. On another machine the program keeps running.
- It starts in `--cwd`, else in `zen`'s folder, or beside another pane in that pane's folder. When that folder is gone, as in a removed worktree, it starts where the worktree came from.
- **On another machine the answer has no `pane` until an app here shows it,** because only the address names it. It gets none of this machine's `ZEN_` variables. When that machine reports no home folder, it runs unshown and the answer has `"unshown":true`.

**With `--task`,** the answer has `first_task`. With `--wait` too, it is at `pane.first_task`, where `zen pane get` and `zen wait` also give it. The server sends the task when the program first reports that it is ready.

| Field | Holds |
| --- | --- |
| `sent` | whether the task went in |
| `reason` | why not: `blocked`, `not_ready`, or `no_status` when nothing was reported in 60 seconds |
| `text` | the last 20 lines on the screen, such as a prompt it waits at |
| `kept` | `true` when the server will still send it, for up to an hour. Don't send it again |
| `why` | why the server gave it up |

### Reading a page

`zen pane read` on a page prints each part in a block, with a random `nonce` that is new for each read, so a page can't fake the end of its own text:

```
<page-data part="text" nonce="8f3a1c09d2b47e65">
the page's text
</page-data nonce="8f3a1c09d2b47e65">
```

`part` is `text`, `links` or `downloads`. A link is its text, a tab and its URL. A download is its path, a tab and `in progress`, `done` or `failed`. A failed one adds a tab and its error. A page wider than its viewport adds a last line outside the blocks that starts with `Overflow:`.

### Worktrees

- **The workspace** is `--workspace`, a folder or a title. Without it, it is the entry of the workspaces file whose folder holds the one `zen` runs in. A linked worktree counts as its main checkout.
- `zen worktree list` prints `{"worktrees":[{"path":"...","branch":"feat/x","head":"4f1c...","locked":false}]}`. `branch` is absent for a detached checkout.
- `zen worktree create` prints `{"path":"...","carry":{"carried":[".env"],"skipped":[...]}}`, and `window` and `workspace` with `--open`. `skipped` holds what should have been copied and wasn't.
- `zen worktree open` prints `path`, `window` and `workspace`.
- `zen worktree remove` takes a branch, a folder's name or a folder. A name that two share is `ambiguous`. A locked worktree is refused, even with `--force`. The branch stays.

### With no app running

- `zen list` prints the saved layout of this machine and of each connected machine, as one window with no `id`. A tab's `id` is its key. Each machine it can't read is named on standard error.
- A close ends the programs, and takes the panes out of the saved layout. It is `refused` by the same rules, and also when a machine it touches has a layout it can't read, or for the last tab or workspace of all.
- A tab is a key from `zen list`. A `w1.t3` address needs the app.
- A machine that is not connected can't change: "air is not connected, so its workspaces can't change."

### Other output

- `zen pane get` adds `canvas`, its tab's `size`, and `last_typed`, such as `{"machine":"air","seconds_ago":41}`, for a pane a person has typed in. `machine` is absent when this server has no name for it.
- `zen hello` prints `{"app":"<version>","protocol":1}` once the server answers.
- `zen awake` prints `{"on":true,"pane":{...},"panes":[{"pane":"t5","name":"build","remaining":2700}],"batteryStop":10}`. `pane` is the caller's own hold, in the shape of one of `panes`.
- `zen machine ls` prints the server's `machine.list`, with `here` set to this machine's name.
- `zen page list` prints `{"pages":[{"name":"release","path":"/..."}]}`. [Files ZenTerm keeps](../core/docs/storage.md#kept-pages) says where they are.
- **As ssh's askpass,** `zen` takes one argument, when `ZEN_ASKPASS_TOKEN` is set and its parent is `ssh`. It sends `ssh.askpass` and prints the answer. With `SSH_ASKPASS_PROMPT=confirm` it exits 1 without asking, and with `none` it exits 0. It never reads standard input.
