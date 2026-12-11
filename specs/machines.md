# Machines

The plan for Stage 3 of the Session persistence epic. ZenTerm on any Mac shows and drives the workspaces, tabs, panes and agents of every machine you add. Working in a workspace on another machine is, and feels, identical to working in one on this Mac. herdr already built this, so it is the map: each section says where ZenTerm follows herdr and where it departs.

Done when the sidebar on this Mac matches the sidebar on the MacBook Air, and on either Mac you can create, change and use the other machine's workspaces, tabs, panes and agents as you would local ones.

## Decisions

- **The word is Machine.** "Add Machine…" takes an SSH target. Each machine shows by its own name.
- **SSH is the transport, through herdr's machines.** Each machine runs its own ZenTerm Server. The local server adds the others and relays their terminals, events and attaches. ZenTerm keeps one connection, to its local server.
- **A workspace lives on the machine that runs it.** Its layout is in that machine's server. Every Mac shows the workspaces of every connected machine. Window frames, the active tab, focus and the sidebar stay per Mac.
- **An offline machine's workspaces stay in the sidebar,** dimmed and marked not connected. They come back live in place.
- **Size:** a Mac that is not showing a pane never sets its terminal's size: a tab off screen, a hidden float or drawer, a workspace not shown, a minimized window, or the app hidden. Among the Macs showing it, the one typed or pasted into last sets the size, as tmux's `window-size latest`; with none typed into, the one that showed it last. Resizing or focusing never takes the size. When no Mac shows it, the size stays. The app tells the server with `shown` on `terminal.attach` and a `SHOWN` frame, settled once per main-thread turn so a canvas rebuild sends nothing. A viewer back after a dropped line keeps its place in the typing order.
- **A Mac that does not set the size draws the terminal at that size** inside its pane, at its own font, so it never reflows or garbles. Columns stay left-anchored, padded or cropped on the right. Rows anchor at the top and pad at the bottom; when the pane is shorter, the view shifts up just enough to keep the cursor row visible, as tmux does, and mouse cells move with it. Its pane header reads "Sized by <machine>" ("Sized by Another Window" for another client on this Mac), with the tooltip "Type here to fit this pane", from when the sizes first differ until another viewer sets the size. It stays while a refit makes them match, because with pane headers off the header it opened is what refit the pane. Typing there takes the size, as above; there is no click to fit. The app asks `terminal.attach` for `resize_notifications` and `size_owner`: the server sends each viewer RESIZE and a repaint when the size changes, and a SIZED_BY frame (kind 8, `{"machine": <core id>}`, `{}` when this viewer sets it, `{"nobody": true}`, or `{"machine": null}` for a viewer an old relay sent, which reads "Sized by Another Mac") when the viewer that sets it changes, each negotiated per hop. A typing viewer gets RESIZE only with SIZED_BY. While nobody sets the size, a pane keeps drawing the last grid set and shows no notice. Each relay names its own client's machine in the attach's `origin`, so the name is the Mac the person sits at however many hops away.
- **Waiting agents** on any machine show in every Mac's sidebar, menu bar and notifications.
- **`zen` talks to its machine's server, not the app.** It works in any pane on any machine, and with no window open. It gains a machine target. This absorbs the old Stage 4.
- **The Linux server is in scope,** as the last tickets. The client stays on the Mac.
- **Today's SSH host workspaces are deleted.** Machines replace them.
- **Out of scope:** Tailscale, a Linux client and Windows.
- **Sidebar order follows herdr.** This Mac's group comes first, then the other machines in the order they were added. Inside a group, the order is that machine's document order, so it matches on every Mac.
- **Every Mac adds every other.** Each direction is its own Add Machine, over SSH, with Remote Login and a key on each Mac. A dialed server never views its dialer back.
- **`zen` moves to the server in one release.** The skill and hooks are rewritten in the same release. The release notes list each changed output field. There is no fallback to the app.
- **`session-persistence` is removed.** The server is always on. A config that sets it to `false` gets one notice on upgrade.
- **An offline machine's workspaces can't be closed.** A close shows a toast naming the machine. Removing the machine clears them.
- **An offline machine's workspaces survive a relaunch,** from a per-Mac copy of its last-read document.
- **A new workspace on another machine starts in its home folder.** The picker also lists that machine's configured workspaces. There is no remote folder browser in this stage.
- **`ssh-host` lines are not migrated.** One toast offers Add Machine, and the card lists those hosts first.
- **The Claude Code draft set-aside is dropped.** The server holds a send until the draft is sent or cleared.
- **Technical calls, taken as recommended:**
  - The Linux servers ship inside the app.
  - `zen` ships for Linux.
  - Verbs that create a pane write labels, and the adopting app writes the layout.
  - ZenTerm never replaces another Mac's own server.
  - Each machine's `shell` key applies to panes on that machine, from any Mac.
  - The SSH host emblem becomes the machine emblem.
  - `ssh.askpass` stays, for machine logins.
  - Git on this Mac runs directly, behind the same `MachineCommand`.
  - A workspace made on another Mac opens in the window holding that machine's workspaces.

<!-- Each section below is owned by one investigator. Edit only your own section, between its heading and the next. -->

## Server

_Owner: server investigator._

zen-server already does almost all of this. Its machines code is herdr-core's, unchanged in the fork, and a spike of two isolated cores on this Mac, plus a Linux core in an OrbStack machine, drove every piece the plan needs. The server work is five small tickets and one Linux install ticket. The Linux build itself is zen-term's.

### The model

- **One server per machine, one line per added machine.** The local server dials each added machine with `ssh <target> sh -c '… exec zenterm-server connect'`, says `hello` with `framed`, and subscribes to that server's events. It keeps a mirror of that machine's terminals and passes their events on with the address prefixed: `air/t7`. Terminal events carry no `machine` field. The prefix is the machine.
- **Calls with a terminal go by address, calls without one take `on`.** `terminal.attach`, `send`, `read` and `wait` on `air/t7` are relayed. `terminal.run`, `machine.exec`, `file.*`, `doc.get` and `doc.set` take `on: air`. The local server relays the stream of a relayed attach on the client's own channel.
- **Documents are per server.** A `doc` event from another machine carries `machine: air`, and holds the name and version only, so a client rereads the value. The cap is 1 MiB of JSON per document.
- **Facts already relayed:** `created`, `status`, `turn`, `title`, `labels`, `size`, `foreground` (program name, argv and cwd) and `doc`. `machine.exec` runs git on the other machine.
- **What a dialed server lets the dialer do is everything; what it lets back is little.** A server that was dialed answers its dialer like any local client. Calls in the other direction, from the dialed server to the dialer, reach only `terminal.send`, `get`, `read` and `wait` on terminals that started work there (`CALLS_BACK`). ZenTerm on the second Mac never meets this limit: it talks to its own server, which has full rights over its own terminals.

### Decisions

- **Every Mac's server adds every other machine.** This Mac adds the Air, and the Air adds this Mac. That is how the Air's sidebar shows this Mac's workspaces. Two servers that added each other do not echo: a `terminal.list` or event stream asked over a machine line returns only that server's own terminals. A Linux server adds nothing, unless an agent there must reach another machine with `zen --machine`. Follows herdr, which has no other way for a second client to see the first.
- **Machine state is an event.** herdr-app polls `machine.list` every 2.5 s because the server sends nothing when a line changes. ZenTerm departs: the server emits `{type: "machine", machine, data: <machine.list entry>}` on every state change, and the `events.subscribe` snapshot gains `machines`. The app already holds one event stream, and a poll per window is a call the stream makes free.
- **A relayed attach stays open across a drop, and resumes by itself.** The server holds the client's channel while the line is down and reattaches it when the line returns. Keys typed in the gap are held by this Mac's server, per viewer, and sent in order when the viewer reattaches within 5 seconds of the first, ahead of any key typed after. Past that, everything held is thrown away, with everything typed until the reattach, so a half-typed command never runs. A server that holds says `held_input` in `hello`, and the app sends typing while the machine is Not Connected only to such a server (see Panes under "An offline machine"). ZenTerm keeps the resume and departs from herdr in one place: a client that says so in `hello` gets no `[line to air lost; reconnecting...]` text in its terminal output, because the machine event already tells it. The layout section's ticket 2 proposes closing the streams instead. Closing throws away the resume the server already does, so this section replaces it.
- **An offline machine's terminals stay in the event snapshot.** The server keeps the mirror while the line is down, with each record as last seen. `terminal.list` drops them, because it asks the machine live. ZenTerm reads the snapshot and the machine state, and dims. A new attach, run, read or `doc.get` on that machine answers `unavailable` at once.
- **The app redials; the server's backoff stays.** The server redials at 250 ms doubling to 30 s, so after a long outage it can take 30 s to notice the machine is back. ZenTerm calls `machine.connect` when the Mac wakes, when the network path changes, and when the person clicks Reconnect. That call dials at once. Follows herdr's server, unchanged.
- **Every build says which build it is.** Every pin of zen-server answers `version: 0.1.22`, so a version compare cannot tell this Mac's server from an older one on a Linux host. The branded build reports its zen-server commit as `build` in `hello`, `server.status`, `--version` and `machine.list`. Update is offered when `build` differs.
- **Linux binaries ship inside ZenTerm.app, built by zen-term.** zen-term's `bin/build-zenterm-server` builds both static musl targets on the Mac with Zig as the linker, and the app carries them in `Contents/Resources/linux/`. Install picks one by `uname -sm`, through the platform mapping the server already has. herdr downloads a release per version instead. ZenTerm departs because its builds turn downloads off, and the ghostty patches the server must carry live in zen-term, so zen-server's release workflow cannot build ZenTerm's server.
- **Install brings terminfo and shell integration.** Drew decided remote terminals get them. Install copies a payload folder, not one file: `zenterm-server`, the `xterm-ghostty` terminfo source and ghostty's shell integration. It puts the integration in `~/.local/share/zenterm-server/` and runs `tic -x -o ~/.terminfo`. With no `tic` there, the machine reports no terminfo. Every pane, here or there, still gets `TERM=xterm-256color`, so sudo and ssh find it on any host; the entry is for a program that asks for `xterm-ghostty` itself. herdr departs here: it always uses `xterm-256color` and installs nothing.
- **Lingering is the server's, already.** On Linux the server runs itself and every holder as systemd user services, tries `loginctl enable-linger` without a password, and reports `keeps_running_after_logout` and `logout_linger_user` in `machine.list`. ZenTerm shows herdr-app's card with the `sudo loginctl enable-linger -- <user>` line when that is false. No server change.
- **New server features are named in `hello`'s `features`.** Two Macs update through Sparkle at different times, so a newer app may talk to an older Mac's server through its own. The app checks a feature before it relies on it, and falls back where one exists: polling `machine.list` without the machine event.

### Protocol additions

| Addition | Shape |
| --- | --- |
| `machine` event | `{type: "machine", machine: "air", data: <machine.list entry>}` on connecting, connected, unreachable, needs_login, needs_update, and on add, rename and remove |
| Snapshot machines | `events.subscribe`'s result and every `missed` carry `machines: [<machine.list entry>]` |
| Quiet loss | `hello {quiet_loss: true}`: no loss text in relayed streams for this client |
| Build | `build: "<zen-server commit>"` in `hello`, `server.status`, `machine.list` entries and `--version` |
| Install payload | `machine add --install` and `machine update` take the folder for `linux <arch>` from beside the app's server, with terminfo and integration |

### Risks

- **Keys written into a dying or silent line are lost.** A key the dead line refuses, or one still queued behind it, is held. A key the dying connection already accepted is gone, and this Mac cannot tell it from one that arrived. A line that goes silent is given up after `machine_timeout` plus a heartbeat, 45 s by default, so keys typed in that time are lost too.
- **A Mac reached over SSH meets macOS privacy prompts nobody sees.** An agent started from this Mac that reads the Air's Desktop or Documents waits on a prompt on the Air's screen. herdr-app shows a card asking for Full Disk Access. Settle it with one add against the Air, starting an agent that lists `~/Documents`.
- **The mesh needs Remote Login and keys on every Mac.** A Mac without Remote Login cannot be added, so the other Mac never sees its workspaces. Settle it on the Air: turn on Remote Login, add both ways, and time it.
- **The Linux cross build needs two rustup targets and one flag.** The first link failed with a duplicate `_start` until `-C link-self-contained=no` let Zig supply musl's start files. `mise.toml` must pin the musl targets, or a fresh Mac fails the build.
- **Server error text says `hc`.** Hints such as `hc machine ls shows when it comes back` and the marker `herdr-core is not installed here` are herdr's. ZenTerm shows its own copy for each error `kind` and never the server's `message` or `hint`.

### Tickets (proposed)

Server tickets the other sections proposed, with this section's call:

- The layout section's ticket 1, the `machine` event, is ticket 1 below, with the snapshot added.
- The layout section's ticket 2, closing relayed streams on loss, is replaced by ticket 2 below.
- The machine section's tickets 1 to 3, facts, askpass, and finding ZenTerm's own server on a Mac, stand as written. Ticket 3 should take the app paths from a build setting, as the rest of the branding does, and also look in `~/Applications`.
- The zen section's server tickets are outside this section's evidence.

1. **zen-server: emit a `machine` event, and put machines in the snapshot.** zen-server, S. No dependency.
   - An unfiltered `events.subscribe` stream gets one `machine` event per line state change, and on add, rename and remove. A test kills a fake machine's line and sees connecting then unreachable then connected.
   - The subscribe result and each `missed` carry `machines`.
   - `hello`'s `features` names `machine_events`.
2. **zen-server: let a client opt out of the loss text in relayed streams.** zen-server, S. No dependency.
   - With `hello {quiet_loss: true}`, a relayed stream gets no bytes on line loss, stays open, and carries the terminal's output again after the reconnect. A test proves the stream resumes on the same channel.
   - Without it, the text is written as today.
3. **zen-server: report the build.** zen-server, S. No dependency.
   - `scripts/zenterm-server` stamps the commit. `hello`, `server.status`, `--version` and each `machine.list` entry carry `build`.
   - A machine's `build` is refreshed on every dial, as its version is today.
4. **zen-server: install a Linux machine from the app's own payloads.** zen-server, M. No dependency. Its tests use a fake payload folder.
   - `machine add --install` and `machine update` against `linux aarch64` or `linux x86_64` copy the matching payload folder from beside the bundled server, with no download.
   - The install puts shell integration in `~/.local/share/zenterm-server/`, compiles the terminfo with `tic -x -o ~/.terminfo` when `tic` exists, and the machine facts report both.
   - A target with no payload fails with kind `install_failed` and names the platform.

zen-term tickets this section implies, for the other sections to plan:

- **Build the Linux payloads and ship them in the app.** zen-term, M. `bin/build-zenterm-server` builds both musl targets and the payload folders, `mise.toml` pins the targets, `bin/build-stamp` covers them, and `bin/release` puts them in `Contents/Resources/linux/`. Needs server ticket 4 for the layout.
- **Redial on wake, on a network change and on Reconnect,** through `machine.connect`. zen-term, S.
- **Read machine state from the event,** with the `machine.list` poll as the fallback when the feature is missing. Part of the layout section's ticket 3.

<details>
<summary>Evidence</summary>

- Verified, spike. Two isolated cores on this Mac, A and B, each with its own `HC_SESSION`, `XDG_STATE_HOME` and `XDG_CONFIG_HOME`, and `SSH_CONNECTION` set so neither went through launchd. A added B with `--via` a script that ran the line under B's session. The binary was `Server/zenterm-server` at zen-server `65a1a1d`; the three commits up to the pin `d7b4c43` touch no machines, relay or remote code. Scripts: `/private/tmp/claude-501/s/010569555055/scratchpad/stage3/spike/`.
- Measured: `machine add` took 63 ms. A's `ls` listed `b/t1` and `b/t2` with `machines: [{name: b, state: connected}]`.
- Verified: A's event stream carried B's `created`, `status` (`working`), `foreground` and `size` events with addresses `b/tN`, and B's `doc` event with `machine: "b"`. Terminal events have no `machine` field.
- Measured: a framed client on A attached to `b/t2` in 1 ms, and typed `echo` came back in 59 ms. To the Linux core through `orb -m`, 20 ms.
- Measured: `doc.get` and `doc.set` with `on: b` worked, and a stale version answered kind `conflict`. A write on one core reached the other core's subscriber as a `doc` event with `machine` in 16 to 19 ms. A document over 1 MiB answered `invalid_params`.
- Measured: killing B's line while B stayed reachable, the redial took 64 ms, the attached stream got the loss text in 63 ms, and the same channel echoed again 60 ms later. With B unreachable, `machine.list` said `unreachable` within 61 ms, the subscriber heard no event, and `terminal.list` dropped B's terminals; `terminal.read` and `doc.get {on: b}` answered `unavailable`. The redial after B came back took 3.9 s; after a 35 s outage it took 26.4 s; `machine.connect` then dialed at once. During the outage the subscribe snapshot still held `b/t1` to `b/t3` with their last status and foreground.
- Measured: to the Linux core, after each of 5 line kills the line was back in 305 to 329 ms, and a key typed after the kill and a key typed after the reconnect both echoed. One earlier run that typed in the same instant as the kill saw no echo in 30 s.
- Verified, code: the mirror is never cleared on line loss, only on remove (`crates/herdr-core/src/remote.rs:253`, `:481`); relayed streams get the loss text and stay registered (`remote.rs:462-478`); line state changes only notify waiters (`remote.rs:273-293`); the backoff is 250 ms doubling to `HC_RECONNECT_MS`, default 30 s (`remote.rs:230`, `:273`, `:333`); `CALLS_BACK` (`remote.rs:600`); `terminal.list` asks each machine live with a 3 s cap and answers only its own terminals when asked over a machine line (`api.rs:278-318`); event streams over a machine line are `here_only` (`api.rs:591`, `events.rs:123`, `:212`).
- Verified, spike: B added A as well. Each listed the other's terminals, once, with no `b/a/` or `a/b/` addresses, and a document write on each reached the other.
- Verified, code: `--version` and `hello` report the Cargo version, 0.1.22, for every pin (`crates/herdr-core/Cargo.toml:3`).
- Verified: install is a CLI step, copies the running build when OS and CPU match, and otherwise downloads (`machines.rs:477-526`); with `HC_RELEASES_URL` empty a Linux target fails with `install_failed: … is linux aarch64, and hc 0.1.22 has no release to download` (run against the OrbStack machine). The pipe looks only on `PATH` and in `~/.local/bin` (`machines.rs:259-263`).
- Measured: both musl targets cross-built on this Mac from `vendor/zen-server` with the ZenTerm branding, Zig 0.17 from `mise.toml` as `cc` and linker, and `RUSTFLAGS=-C link-self-contained=no`: aarch64 in 101 s, x86_64 in 93 s, both "statically linked". 7.5 MB and 8.6 MB; 3.2 MB and 3.4 MB gzipped. The app is 44 MB today.
- Verified, OrbStack Ubuntu arm64: the aarch64 binary copied to `~/.local/bin/zenterm-server` ran, `machine add --via 'orb -m zs3linux sh -c'` connected, `machine.list` reported `keeps_running_after_logout: true` and `logout_linger_user`, and the server and holder ran as `hc-serve-*` and `hc-hold-*` systemd user services.
- Verified: `infocmp -x xterm-ghostty` from the app's bundled terminfo, piped to `tic -x -o ~/.terminfo -` on Ubuntu, installed it; `tput colors` answered 256, and a terminal run with `TERM=xterm-ghostty` worked.
- Verified, code: Linux lingering and systemd services (`platform/systemd.rs:71-135`, `:310-460`); the first SSH start captures the login environment (`platform/linux_login.rs`); a terminal's default `TERM` is `xterm-256color` (`api/run.rs:253`).
- Verified, herdr: herdr-app polls `machine.list` because machines send no events (`herdr-app/src/window.rs:786-788`, `:847`); its add dialog runs `hc machine add --json` and sends a password or a missing core to a terminal, warns about Full Disk Access on a Mac, and shows the linger card (`herdr-app/defaults/mods/machine-add/main.js:120-170`); herdr's panes use `xterm-256color` so remote hosts need no terminfo (`herdr/src/pane.rs:103-109`).

</details>

## Layout and sidebar

_Owner: layout investigator._

### Following herdr

herdr-app is the map. It keeps one versioned layout document per machine, in that machine's core, and every client writes any machine's document with `doc.set {on}`. A `doc` event carries no value, so a client rereads the whole document. ZenTerm follows that shape and departs in four places:

| | herdr-app | ZenTerm | Why |
| --- | --- | --- | --- |
| Conflict | Rereads, replaces its model with the stored copy and drops the local edit, with a "Layout changed elsewhere" toast | Rereads, merges its edit onto the stored copy by workspace and tab, and writes again | Drew's rule: reapply my change, never lose it |
| Schema | None. Unknown fields ride along in a `rest` map | An explicit `schema`. A reader that finds a newer one never writes it | Swift `Codable` drops unknown fields, so an older writer would erase a newer one's fields |
| An offline machine | Its spaces stay as last seen, in memory only. Panes are not marked | Its workspaces stay, also across a relaunch, from a per-Mac copy. Rows dim, and each pane's header says the machine is not connected | Drew's rule: they stay in the sidebar, dimmed |
| Machine state | Polls `machine.list` every 2.5 s | A server `machine` event | The app already holds one event stream. Polling is the fallback until the event ships |

### The documents

- **Each machine's `zenterm` document holds only that machine's workspaces.** This Mac's workspaces are in the local server's document. The Air's are in the Air's, read and written through the local server with `on: air`.
- **Any Mac writes any machine's document.** Editing an Air workspace on this Mac writes the Air's document. There is no owner per workspace.
- **Addresses are stored as the owning machine sees them:** `t7`, never `air/t7`, and a terminal on another machine as `<server id>/t7`. The app qualifies them with the machine's name on read and strips it on write. A machine's name is the local core's name for it, so two Macs may name the Air differently. `doc.get` and `doc.set` pass the value through unlocalized, so this has to happen in the app.
- **The window a workspace sits in stays per Mac,** in `LayoutViewMemory`, as today. The document is a flat list of workspaces. Its order is that machine's shared workspace order.

### Schema 2

Schema 2 replaces schema 1 in one change:

- `Workspace.host` goes, with the SSH host workspaces.
- `Tab.key` becomes required. Every tab already has one (`TabController.key`).
- `Terminal.pane` goes. The pane's token lives in its `zen.pane` label.
- `Terminal.record` stays in schema 2. The app reads a pane's name and parent from the document until the zen ticket that reads them from the terminal record (ZEN-1121), which drops `record` and bumps the schema to 3.
- `core` stays, per document. It is that machine's core id.
- `LayoutViewMemory` keys tabs by tab key, and the focused pane by terminal address, instead of by position. Another Mac can insert or remove a tab, so positions stop meaning anything.
- **Migration.** A schema 1 document is read once, its SSH host workspaces dropped, and written back as schema 2. Schema 1 view memory is converted by position on that same launch.
- **A newer schema is never overwritten.** Today a document the app cannot read is replaced by an empty layout on the first write. With two Macs on two versions, that erases the newer Mac's layout. A machine whose document has a newer schema shows one row, "Update ZenTerm to show air's workspaces", and its document is never written.
- **Any field change bumps the schema.** Several app versions now write the same document, so there is no additive field that stays at the same schema. This changes the rule the agent work spec assumed for `Record.work`.

### Subscribing and reading

- The app's one `events.subscribe` stream already carries `doc` events for every document, local and relayed. A relayed one has `machine: "air"`. `TerminalServer.onDocumentChanged` hears each one, and `onDocumentsMissed` hears `missed` and every subscribe, the first included, since a read just before it may have raced a write.
- A `doc` event for `zenterm` whose version is above the one the app holds starts a reread of that machine's document. An event at the app's own version is the echo of its own write and is ignored.
- A `missed` notification, a reconnect of the app's own link, and a machine coming back each reread every machine's document. The server reports a machine's resubscribe as a local `missed`.
- At launch, this Mac's document loads within the 2 s budget, as today. Each other machine's workspaces show at once from the per-Mac copy, marked Connecting, and go live when their document is read.

### Writing, and the conflict rule

One sync slot per machine holds the last document read or written, its version, and a write in flight. `LayoutRecorder` becomes one recorder per slot. Each captures only that machine's workspaces.

A write sends the capture at the slot's version. On `conflict`:

1. Reread the stored document and its version.
2. Merge three ways: the slot's base, this Mac's capture, and the stored copy.
3. Write the merge at the new version, and repeat from 1 on another conflict, up to 5 times.
4. Apply the merge to the app, because it holds the other writer's change.

The merge works on keys:

- **Workspaces.** Start from the stored list and its order. Add the ones this Mac added, after the workspace that preceded them here. Remove the ones this Mac removed. One this Mac moved goes to its new place.
- **A workspace both changed.** Its name and pinned name come from whichever side changed them. Its tabs merge by the same rules.
- **A tab both changed** takes this Mac's version whole. That is the change being reapplied.
- **One side removed what the other changed.** The removal wins, and the change goes with it.
- **A workspace whose tabs the two sides removed between them** goes, since a workspace with no tabs is unreadable.

`TerminalServer.saveDocument` takes the version and throws `DocumentConflict` to its caller, because only the chrome knows the schema it would merge. `LayoutSyncSlot` holds the version, the stored copy and the base, and `LayoutMerge` is the pure merge. A reread that finds a newer schema never writes. The slot's base is this Mac's last capture, or what the app shows after it applies another writer's change, never the merge. zen's rename writes use the same reread and retry, one field at a time.

### Applying another writer's change live

A reread that differs from what the app shows is merged with the current capture, and the result is applied:

- **A new workspace** builds the way restore builds one, and its panes attach by address. It opens in the window holding that machine's other workspaces, else the key window. With no window open the sync has stopped, so nothing applies until a reopen restores.
- **A removed workspace or tab** closes here by detaching its surfaces and its tab-scoped tool floats, never ending their terminals. The Mac that removed it already ended or kept them. The document decides which panes leave, so a parent it removes never closes a child it keeps.
- **A new or changed tab** rebuilds its pane tree. Each pane whose address is still in the tree keeps its surface. A new address attaches. A pane that left detaches. A new tab builds the way restore builds one, so a recipe tab in a configured workspace on this Mac takes its config. A pane's name and parent come from its terminal's labels on attach. A kept tab takes its main pane from the document's recipe, and keeps its own when the document holds no recipe.
- **Tab order and the pinned names of tabs and workspaces** update in place. A changed workspace name or pin refreshes the workspace pickers and the menu bar. Workspace order does not move a row, since the sidebar orders a machine's workspaces by seat. A tab's drawers and pane floats from another writer apply live as a relaunch restores them: one on an address the tab does not show opens hidden, and a drawer only into an empty slot. It attaches as an adoption does, so a terminal gone meanwhile ends it instead of starting a fresh shell. Only whether each shows stays per Mac.
- After applying, the recorder treats the applied document as written, so the change is never written back. A change of this Mac's not yet written when another writer's arrives is written after the apply, merged onto it. A document readied for a slot that was retired or reread meanwhile is never applied, and the later reread shows its own. A machine renamed meanwhile readies again under its new name.

### View state when its target goes

The live path closes things through the same code a local close uses, so the view state follows the local rules:

- An active workspace removed elsewhere hands the selection to the next workspace in the sidebar, else the previous one.
- An active tab removed elsewhere hands it to the tab that took its place.
- A focused pane that left moves focus as a local close does.
- A window whose last workspace another Mac closed closes, as it does when you close it here.
- At launch, view memory for a key no document holds is dropped.

### The sidebar

- **Group by machine.** This Mac's workspaces come first, then each other machine in the order it was added. The group's order is its document's order, so it matches on every Mac. A folder and its worktrees stay together inside the group, as `WorkspaceOrder` groups them today.
- **One Workspaces section per machine, once a second machine exists.** Each is today's Workspaces section: its caption names the machine, with the + that makes a workspace there and a fold chevron, the one new part. Its state shows when not connected. Folding is per Mac and remembered per machine id. With one machine the sidebar is today's. This Mac's caption is its host name up to the first dot, the name its server gives its core. Only this Mac's section has the + until ticket 10 gives another machine's + somewhere to go. A folded section keeps the active workspace's row and folds to its caption alone when the active workspace is elsewhere. Its hidden rows leave the arrow walk and keep their numbers.
- **The Agents section stays as it is,** except that an agent whose machine is offline keeps its last state, with the faint treatment of that machine's workspace rows. The canvas's options for agents by machine are not in this stage.
- **Numbering runs across groups,** in sidebar order, as it does today.
- The Remote Hosts section and `WorkspaceOrder.hosts` go with the sidebar grouping, before the SSH host removal.

### An offline machine

- **Its section folds** when the machine goes not connected, needs login or needs update, never on connecting. It returns to its remembered fold when the machine reconnects. The auto-fold never changes the remembered fold, and an unfold by hand holds until the state next changes.
- **Rows** use the faint ink `NavRow` already has for a closed workspace. The header says Not Connected or Needs Update. A machine that needs login shows its Log In button and no state word.
- **Panes** keep their last screen. Their header shows a new `TerminalLinkState` case for an unreachable machine, beside `.reconnecting` and `.waiting`. It says "air is not connected. What you type is held for 5 seconds and sent if air reconnects by then. This pane comes back when air reconnects." Typing goes to this Mac's server, which holds it under that cap. An hours-long hold would land as a surprise, the reason `inputCutoff` exists. A server whose `hello` lacks `held_input` gets no typing while the machine is Not Connected.
- **You can** switch to its workspaces and tabs, scroll, search, select and copy.
- **You can't** split, open a tab, rename, move or close, or type to a server without `held_input`. Each needs that machine's server or document. The command shows a toast whose title names the refused action, "Can't Split", and whose message names the machine. `zen pane split` and `zen tab new` there are refused with the same message.
- **Coming back.** The machine's state turns connected. The app rereads its document, merges it onto the copy it showed, and applies changes made there while it was away. Each pane reattaches in place.
- **The line.** The app says `quiet_loss` in `hello`, so a relayed attach stream gets no loss text and stays open, and the server resumes it with a repaint when the line comes back. The machine's state, not the stream, marks each pane unreachable. A pane comes back once the machine is connected and its repaint arrives: the server lists the machine connected before it reattaches each viewer, and sends a viewer no other signal. A stream that closes while the machine is down gets `unavailable` from `terminal.get`, and `ServerConnection` waits on it instead of ending the pane.
- **Coming back** shows the pane's screen: the server repaints each resumed pane, so output made there while it was away shows. A layout change made there shows through the live apply, from the reread the machine's return starts.

### A workspace on another machine

- **Choosing the machine:** the + on a machine header, or a "New Workspace on air" row in the workspace picker for each connected machine. This follows herdr's `space.new {machine}`.
- **Choosing the folder:** it starts in that machine's home folder, as in herdr. The picker has no remote folder browser in this stage.
- **A machine whose server reports no facts,** such as a Mac on a release older than machine facts, still opens one. Its home is the folder `pwd` prints there with no folder, else `/`. Its shell is `$SHELL -l -i`, else `/bin/sh`.
- **Every pane in a machine's workspace runs on that machine:** splits, tabs, drawers, pane floats, tool floats and Scratch. The one exception is a helper float a `--machine` run opens under its parent: it runs on its own machine, and the parent's document holds it at that machine's address (`<server id>/t7`). A tool float whose command that machine lacks opens no pane and says so. A run that fails there leaves its pane open with the error.
- **Configured workspaces for a machine** come from that machine's own `~/.config/zen-term/workspaces`, read with `file.read {on}`. They list under the machine in the picker.
- **Worktrees and branches on a machine** come from the machine facts section's `MachineCommand` tickets. The layout tickets need nothing more: a worktree is a workspace in its machine's document, with the `worktree` field it has today.

### Tickets (proposed)

1. **zen-server: emit a `machine` event when a machine's line state changes.** zen-server, S. No dependencies. For the server investigator.
   - An unfiltered `events.subscribe` stream gets `{type: "machine", machine, state}` on connected, connecting, unreachable, needs_login and needs_update.
   - Today going down emits nothing, so a client polls `machine.list`.
2. **zen-server: close relayed attach streams with a reason when a machine's line drops.** zen-server, S. No dependencies. For the server investigator.
   - On line loss each relayed stream gets a close frame with reason `machine_unreachable`, and no text goes into the terminal's output.
   - An attach to that machine's terminal while it is down answers `unavailable`, as today.
3. **Hear document and machine events, and write documents with a version.** zen-term, S. Depends on 1 for the machine half.
   - A `doc` event, with or without `machine`, reaches a `TerminalServer` handler with name, machine and version. So does `missed`.
   - `loadDocument` and `saveDocument` take `on`. `saveDocument` takes the version and throws `conflict` to the caller. The test that pins last-writer-wins is replaced by one that pins the throw.
4. **Layout schema 2, with migration and a never-overwrite rule for a newer schema.** zen-term, M. No dependencies.
   - A schema 1 document and view memory migrate on launch, dropping SSH host workspaces. A test proves the migrated layout restores the same windows, tabs and panes.
   - Tab keys are required. View memory finds tabs by key and the focused pane by address.
   - A document with a newer schema is never written. A test proves the recorder skips it.
5. **Merge on conflict: reread, reapply, retry.** zen-term, M. Depends on 3 and 4.
   - A pure merge of base, this Mac and stored, with a test per rule in "Writing, and the conflict rule".
   - Two writers that change different tabs of one workspace at the same version both land. A test drives this against a real server.
6. **One document per machine: read, cache and restore every machine's workspaces.** zen-term, M. Depends on 3, 4 and the machine list from the machine facts section.
   - At launch the Air's workspaces show from this Mac's copy, then live once its document is read.
   - Addresses are stored bare and qualified on read. A test round-trips `air/t7` through a write.
   - Editing an Air workspace on this Mac writes only the Air's document.
   - Each machine's sync slot starts from the document and version its restore read, not a later reread, so a write another Mac made in between merges instead of being written over. A slot made when the last window reopens starts from that reopen's read.
7. **Apply another writer's change live.** zen-term, L. Depends on 5 and 6.
   - A tab added on the Air shows on this Mac with no relaunch, and its panes attach.
   - A tab closed on the Air closes here, and its terminals are not ended by this Mac.
   - A pane split elsewhere keeps the surfaces of the panes that stayed. A test checks surface identity.
   - Applying a change never writes it back. A test counts the writes.
8. **Group the sidebar by machine.** zen-term, M. Depends on 6. Lands with or after the SSH host removal.
   - `WorkspaceOrder` groups by machine, this Mac first, and keeps worktrees under their folder inside a group.
   - A header per machine shows a fold chevron once a second machine exists, and this Mac's shows the +. A window test drives the chevron once. The header's state comes with ticket 9. Its Log In and Update sit in the header's trailing slot while the machine needs them, and run the palette's actions.
9. **Show an offline machine in place, and bring it back live.** zen-term, M. Depends on 1, 2, 6 and 8.
   - Rows dim and the header says Not Connected. Each pane's header shows the unreachable link state and drops typing.
   - At launch, another machine's workspaces restored from this Mac's copy show Connecting until the machine connects. Ticket 6 restores them unmarked.
   - Split, new tab, rename, move and close show a toast naming the machine, and change nothing.
   - When the machine comes back, each pane reattaches in place, and a change made there while it was away shows. `ServerConnection` waits on `unavailable` instead of ending the pane, with a test.
10. **Make a workspace on another machine.** zen-term, M. Depends on 6 and 8.
    - The header's + and "New Workspace on air" open a workspace in the Air's home folder, written to the Air's document.
    - The picker lists the Air's configured workspaces from its own workspaces file.
<details>
<summary>Evidence</summary>

- **Verified, code.** Conflict resolution today is last writer wins: on `conflict` it rereads only the version and writes the same JSON again (`Sources/TerminalKit/TerminalServer.swift:236-251`). `Tests/ServerKitTests/TerminalServerDocumentTests.swift:31-50` pins it: another writer's `{"by":"other"}` is overwritten.
- **Verified, code.** The layout loads only at launch and on a reopen with no windows (`AppDelegate.swift:416`, `:874`). Nothing reads it again. `TerminalWatch` drops every event without `terminal` (`Sources/ServerKit/TerminalWatch.swift:145`), so `doc` events are lost though the app subscribes unfiltered (`ServerConnection.swift:493`).
- **Verified, code.** The recorder writes one document from every window's workspaces (`AppDelegate.swift:896-905`). View memory pairs tabs and panes by position (`LayoutViewMemory.swift:15-17`).
- **Verified, code.** An unreadable document becomes an empty layout (`AppDelegate.swift:527-533`), and recording starts after the load (`:621-626`), so the first write replaces it.
- **Verified, code.** `LayoutRestore` skips SSH host workspaces (`LayoutRestore.swift:51-54`). `Tab.key` is optional in the document (`LayoutDocument.swift:27`) but every `TabController` has one (`TabController.swift:334`).
- **Verified, code.** Pane tokens come from a per-Mac counter in `NavRegistry` (`NavRegistry.swift:16-35`), so two Macs mint the same numbers.
- **Verified, code.** On line loss the server writes `"\x18\r\n[line to air lost; reconnecting...]\r\n"` into each relayed stream and drains them without a close (`zen-server crates/herdr-core/src/remote.rs:462-478`). `ServerConnection.streamClosed` ends a pane when `terminal.get` fails with anything but disconnect (`ServerConnection.swift:314-325`). `awaitRestart` already retries `unavailable` with backoff (`:663-681`).
- **Verified, code.** `doc.*` replies are not localized (`remote.rs:1048`). Relayed `doc` events get `machine` (`remote.rs:549-555`, `events.rs:179-185`). No event is emitted when a line changes state (`remote.rs:273-293` only notifies waiters).
- **Verified, spike.** Two isolated cores, the second added to the first as `air` through `--via`. A stale `doc.set` returns kind `conflict`, locally and with `on: air`. The Air's own write and this core's write both raise events on this core's unfiltered stream, the relayed ones with `"machine": "air"`. The local and `air` documents are separate. Script: `/private/tmp/claude-501/s/010569555055/scratchpad/layoutspike/spike.py`.
- **Measured, spike.** With the line down, `machine.list` says `unreachable` and `doc.get {on: air}` answers `unavailable` in under 0.01 s. The subscriber heard nothing while it was down. 1 s after the line came back it heard one `missed`. Script: `/private/tmp/claude-501/s/010569555055/scratchpad/layoutspike/offline2.py`.
- **Verified, herdr-app.** One document per machine, `doc.get/set {on}` (`src/mirror_sync.rs:77,95`). On conflict the stored copy replaces the model and the toast says "Layout changed elsewhere" (`src/window.rs:2375-2411`). Spaces sort by machine (`src/model.rs:184-186`). Machine headers with state, + and fold live in `defaults/mods/spaces/main.js:353-412`. No document schema; unknown fields kept in `rest` (`src/mirror.rs:22-37`).

</details>

## Machine facts, Add Machine, and removing SSH hosts

_Owner: machine investigator._

Every fact the chrome reads about a pane or a workspace comes from the machine that runs it. The chrome asks that machine through the local server, the same way for this Mac and for any other. Nothing per pane reads this Mac's processes, files or environment directly.

### Where each fact comes from

| Fact | Today | From now on | Same for this Mac |
| --- | --- | --- | --- |
| Foreground program: name, arguments, at the shell | A local pid read by `ProcessArguments` and `ForegroundGroup` | The server's `foreground` fact, which already carries `pid`, `name`, `argv`, `cwd` and `password_input`, plus a new `shell` flag | Yes |
| A pane's folder | Shell integration's OSC 7 | The `foreground` fact's `cwd` for a server pane | Yes |
| Interrupt | `killpg` on the local group | `terminal.interrupt` | Yes |
| Git: repo root, branch, churn, worktree list | `GitCommand` and `.git/HEAD` reads on this Mac | `git` run on the machine by `MachineCommand` | Same caller, two transports |
| Worktree create, remove, carry and the removal check | `WorktreeStore`, `WorktreeCarry` and `FileManager` on this Mac | `git` and one carry script run by `MachineCommand` | Same caller, two transports |
| Home, login shell, OS, CPU, shell integration folder | `NSHomeDirectory`, `$SHELL` and the app bundle | New machine facts the server reports | Yes |
| A terminal's environment | The app's whole inherited environment, sent with every run | Only what the chrome adds; the machine's server supplies the rest | Yes |
| Folder picking for a new workspace | `NSOpenPanel` | A typed path, checked on the machine | `NSOpenPanel` stays for this Mac |

- **Foreground facts move below the seam.** `TerminalSurface` exposes one `foreground` value with `name`, `argv`, `cwd`, `atShell` and `passwordInput`. A server pane fills it from the `foreground` event. A direct pane, run because its server terminal did not start, fills it from the local pty inside TerminalKit. `ProcessArguments`' pid reads and `ForegroundGroup` leave the chrome. `PaneIdentity`, `ProcessIcon`, `PaneCanvasController.jobName`, `ToolFloatController`, `PaneWait` and the `pane.list` process listing read the value. Its argument parsing (`programName`, `scriptName`, `commandName`, `isInteractiveShell`) stays, since it works on any argv. The value also carries `pid`, which `pane.list` reports as the pid on the terminal's machine. A direct pane's `atShell` keeps the session-leader check, inside TerminalKit (`LocalForeground`). A served pane whose shell sends OSC 7 keeps it, since libghostty passes on only this Mac's: the foreground cwd would resolve symlinks and follow a job's own `cd`. `SSHConnection` keeps its own read of an ssh master's command line until the SSH host workspaces go, since that pid is the local ssh, never a pane's program.
- **The server reports `shell`, so the chrome never asks a pid's session.** It computes "the terminal's own shell is in front" already (`foreground.rs`) and emits it as `foreground.shell`. That replaces `ForegroundGroup.isShell`, whose `getsid` and `login` parent check mean nothing for another machine's pid.
- **A server pane's folder is the `foreground` cwd, not OSC 7.** libghostty drops an OSC 7 whose host is not this Mac, so a remote shell's folder never arrives that way. herdr-app reads the same field. The server polls it every 500 ms, so a `cd` shows up to half a second later than today. A direct pane keeps OSC 7.
- **`MachineCommand` runs one program in a folder on a machine.** For this Mac it runs `Subprocess`. For another machine it sends `machine.exec` with `on`. Every caller takes a machine and goes through it, so git, worktree and carry code has one path. It is two transports because a local exec through the server costs 80 ms where git itself costs 6 ms, and the server refuses a 17th concurrent exec. The sidebar's branch probe and the ⌘P picker's churn fan-out would hit both. herdr-app makes the same split in `folder_info`. Git facts come from one `git rev-parse --absolute-git-dir --show-cdup --show-toplevel HEAD --abbrev-ref HEAD`, herdr-app's `--show-toplevel` read plus three fields, and no longer from `.git/HEAD` files: `--show-cdup` keeps the folder's own spelling, and the full `HEAD` names a detached checkout. `GitRepoStatus` keys its cache by machine and folder. Its branch probe reruns git on this Mac only when the HEAD file's modification time moves, and on another machine at most every 10 s per folder, so the 1.5 s title poll costs a `stat`.
- **Carry is one script.** `WorktreeCarry` runs a `sh` script through `MachineCommand`, on this Mac too: one run reads every path's kind and `realpath`, Swift decides, and each carried entry is one `cp -pR` run, which keeps a link as a link, so no `ln -s` is needed. The carried-files check before a removal runs on the machine the same way. `WorktreeStore.root` is `~/.zenterm/worktrees` under the machine's home.
- **A file link in a pane on another machine opens a copy from that machine.** `GhosttySurface` opens a link with a scheme other than `file` on this Mac, and hands a path or `file://` link in a pane with a machine to the chrome as a `RemoteFileLink`, left as clicked for that machine to resolve: relative ones join the pane's `foreground` folder. libghostty resolves a relative link against this Mac's files, so it can't. `RemoteFileOpener` fetches a regular file with one `sh` script through `machine.exec`, which prints the path to stderr and the bytes to stdout, capped at the 8 MB `machine.exec` keeps. It writes a read-only, quarantined copy under `Remote Files/<machine>/<a folder per open>/<name>` in this Mac's temp folder and opens it. A folder, a missing file, anything not a regular file, a file over the cap or an unreachable machine opens nothing and shows a toast.
- **The server reports machine facts.** `hello`, `server.status` and each `machine.list` entry gain `home`, `shell` (the `own_shell` argv), `configured_shell` (that machine's own ZenTerm config's `shell` key followed by `shell-args`, or null), `os`, `arch`, `integration`, the folder of ghostty's shell integration on that machine, or null, and `bin`, the folder of the app's binaries the server runs from, or null. That server appends `bin` to a terminal's `PATH`, and a run on another machine sets `GHOSTTY_BIN_DIR` to it. The local server reports this Mac's. `ShellLaunch` and `ShellIntegrationLaunch` take these facts instead of `$SHELL`, the home folder and the bundle path. This Mac keeps `$SHELL`, its home folder and the `shell` key, which its server inherited from the app, and the integration extends this Mac's own `ZDOTDIR`, `ENV`, `HISTFILE`, `XDG_DATA_DIRS` and `MANPATH` as libghostty does. A machine with no integration folder runs its shell plain: no prompt marks, so no busy tracking and no exit marks for `zen pane run` there.
- **A run sends only the chrome's variables.** `TerminalServer.request` sends the app's whole environment today, so a remote shell would get this Mac's `PATH`, `HOME` and `TMPDIR`. It sends the identity variables, the `ZEN_*` variables on this Mac only, the integration's variables and the pane's own, and the machine's server supplies its base environment, as `terminal.run` already does. This Mac departs in one variable: its run also sends the app's `PATH` with the app's binaries' folder appended, because this Mac's server inherited the app's environment and a shell with no integration (`/bin/bash`, `sh`, `csh`) would otherwise lose `zen`. A test asserts this Mac sends `PATH` and none of the app's other variables, such as `HOME` or `TMPDIR`.
- **This Mac's integration folder falls back to the app's own.** A dev build's server and a test's server sit outside ZenTerm.app and report `integration: null`, so this Mac uses the folder in the app's bundle when its server reports none.
- **Each machine's `shell` config key is its own.** Its server reads `shell` and `shell-args` from the ZenTerm config on that machine and reports them as `configured_shell`. Any Mac starting a pane there reads them as this Mac reads its own key, so a pane on the Air runs the Air's configured shell whichever Mac starts it. A machine with no `shell` key runs its own login shell, the argv it ran before. A path like `/opt/homebrew/bin/fish` may exist on one machine only, so no Mac sends its own key to another. A changed key reaches another Mac's app with its next machine list, such as on a reconnect or a relaunch: its server refreshes the facts every 3 seconds but sends no machine event for them. The server's own run with no argv starts the same shell, started as that machine starts its own shell when the key has no arguments.
- **`PathDisplay` takes the machine's home**, so a remote home folder reads as its own name.
- **A pane's `zen awake` hold belongs to its machine's server.** zen-server holds a Mac with an IOKit `PreventUserIdleSystemSleep` assertion through `awake.on`, `awake.off` and `awake.status`, and refuses on Linux and Windows: "zen awake holds only a Mac." A hold ends with its pane, after its `duration`, on `awake.off`, or below `keep-awake-battery-stop` in that machine's own ZenTerm config, and outlives the app. The app keeps only the person's own Keep Awake hold. A hold on another machine does not light this Mac's indicator: the popover lists it under that machine's name with an End button, which sends `awake.off` with `on`. Turning Keep Awake off on a Mac ends that Mac's holds only.
- **These stay per Mac on purpose:** the person's Keep Awake hold, `WorktreeServerSessions` (dev builds in this Mac's worktrees), logs and diagnostics. Agent hook setup, the theme file nvim reads, the nav socket and `zen pane run`'s output files belong to the zen and agent hooks section.

### Add Machine

herdr-app's Add a machine dialog lists the Hosts in `~/.ssh/config` beside a typed target, runs `hc machine add`, and sends anything that needs an answer to a terminal: "Run `hc machine add` in a terminal", with a Copy button. ZenTerm follows the dialog's shape and its Settings > Machines list, and departs on answers: it already asks ssh's questions in its own UI, through `zen` as `SSH_ASKPASS` and `SSHLoginPrompt`. Sending a person to a terminal to type a password is the thing the Connect screen was built to avoid.

- **The server's CLI logs in without a terminal when asked.** `machine add` and `machine login` gain `--askpass`. Login then keeps the caller's `SSH_ASKPASS`, sets `SSH_ASKPASS_REQUIRE=force`, and needs no TTY. Today `machine add` skips the login when stdin is not a terminal, and `login` sets `SSH_ASKPASS_REQUIRE=never` and refuses outright. The login opens the shared ssh master the server's connections ride, so the app never runs ssh itself.
- **The app drives the bundled CLI off-main**, as `ServerEndpoint` already runs `server status`. Add is `machine add <target> [--name] --askpass --json`. On `hc_missing` or `incompatible` the card asks, then reruns with `--install`. The master from the first login is still up, so nothing asks twice.
- **The Add Machine card** is a `ModalShell` form. The target field has suggestions: the Hosts from `~/.ssh/config` and its includes (`SSHConfigFiles` gains a host listing), and for an upgrading user their old `ssh-host` lines first. Name is optional; the server picks one from the host. The card follows the Edit Machine redesign's Add Machine boards: Target in mono with `user@host` as its placeholder, then Name, then one message line under the fields. Add waits for a target. The line shows each step with a spinner: Reaching <target>… while it logs in and connects, then Installing ZenTerm Server on <target>… (the CLI runs login and connect in one process, so they show as one step). A question from ssh shows on that line: Trust or Cancel for a new host key, Continue or Cancel for another yes/no, a secure field for a secret. Cancel and Esc during the login or the connect end the CLI's process group, ssh with it, and close the card. A click beside the card stops it the same way. The server finishes an add whose request already reached it, so a cancelled add removes the machine it adds: the one with its target that was not in the list when the add began. One add of a target runs at a time across windows, so that machine is never another window's. A target with a port is compared as the server stores it, `ssh://user@host:port`, so it is not suggested again and reads Already added. Installing ZenTerm Server cannot be stopped, so Cancel is disabled while it copies. Install asks first and states the consequence: it copies ZenTerm Server into the account's home folder on that machine and starts it there. The CLI learns the platform only as it installs, and Windows puts it under `%LOCALAPPDATA%`.
- **After it connects, the card says what the machine still needs,** as herdr-app does. A Linux machine that stops programs at logout gets the `loginctl enable-linger` line with Copy. A Mac gets a note that macOS asks on that Mac's own screen before a program reads Desktop, Documents or Downloads.
- **Background reconnects never log in or install,** as in herdr. Only a person's click does.
- **Settings > Machines replaces Settings > Remote Hosts.** A row shows the machine's name, its target, and its state word at the trailing edge in muted ink: Connected, Connecting, Needs Login, Needs Update, Not Connected. Connectivity takes no color, as today. ↩ or a click opens the machine's form, built from the Edit Machine redesign's EM0 and EM1 boards: Name, then a Connection box with the state word, the target as a read-only mono line, the one action the state needs (Reconnect, Log In or Update), and a line that is never empty (a connected machine whose server reports no build reads Its server is an older ZenTerm release., and is offered no Update, because that server belongs to the ZenTerm.app there): the state's detail at rest, progress, the result, or the reason it failed. Remove sits in the footer. Remove confirms with the consequence: its workspaces leave this Mac's sidebar, and its programs keep running there.
- **Log In** runs `machine login <name> --askpass` with `zen` as `SSH_ASKPASS`. The form's Log In opens the same setup card as the palette's Log In to <machine>, which asks ssh's questions, and the form comes back after it with the state the server reports. **Reconnect** is the action of a connected or unreachable machine. It asks `MachineRedial` for a dial now and shows Reconnecting… until the dial ends. **Update** shows when the state is Needs Update, and as an offer when the machine's `build` differs from this Mac's bundled server's. It takes the box's one action, so Reconnect waits until the machine updates. It runs `machine update`, whose restart keeps the machine's terminals running.
- **State comes from the server.** The machine list and its states arrive on the server's events if the server section adds a machine event; otherwise the app reads `machine.list` every few seconds while a window is open, as herdr-app does.
- **In the sidebar,** each machine's group header carries its name, its emblem and, when it needs one, a Log In or Update action. Where the group sits and how its workspaces dim belongs to the layout section.
- **The palette** gains Add Machine…, Log In to <machine> and Update <machine>, listed only while a server runs. Log In to and Update open the same card, which starts the change as it opens and asks ssh's questions on its message line.

What moves from the SSH host feature into `Features/Machines`, renamed for machines:

| Kept | Becomes |
| --- | --- |
| `SSHLoginPrompt`, `SSHLoginQuestion`, `SSHLoginOutput` | The login questions of a machine login |
| `SSHFailureReason` | Why a machine login failed |
| `ssh.askpass`, `zen` as askpass, `AskpassResult` | Unchanged on the wire; the token names a machine login, not an `SSHConnection` |
| `SSHConfigFiles` | Plus a Host listing for the suggestions |
| `HostSignature`, `HostEmblemView`, `HostEmblemMotion`, `HostEmblemGlyph`, `SeededGenerator`, `Motion.HostConnect` | A machine's emblem, drawn from its id. The Add Machine board draws no emblem, so the card shows none |
| `AddSSHHostOverlay`'s form and edit mode | The Add Machine card and the machine form |
| `SettingsSSHHostsSection`, `SSHHostRow` | Settings > Machines |

### Removing SSH hosts

Deleted outright: `SSHConnection`, `SSHLaunch`, `SSHHostProbe`, `SSHHostResolver`, `SSHHostStatus`, `SSHHostStatusCenter`, `SSHHostEntry`, `SSHHostID`, `SSHHostsWriter`, `SSHSocketSweep`, `ControlSocketWatch` and `HostConnectView`, with:

- the `ssh-host` key in `GeneralConfig`, its parser and writer, and its block in `docs/config/config`;
- the host rows in the sidebar, the collapsed lead and `WorkspaceOrder`, and the host block in the ⌘P picker;
- `WindowSelection`'s host case and the host paths in `WindowController`, `WorkspaceController` and `AppDelegate`;
- `ssh:<host>` in `ControlAddress` and `docs/control-protocol.md`, and the SSH branch of `pane.interrupt`;
- the host notes in `docs/architecture.md`, `docs/design-system.md` (the `handOff` motion, the online dot) and `docs/swift-conventions.md`;
- the SSH tests, their entries in `.swiftlint/baseline`, and the askpass note in `bin/run` only if askpass goes.

**A user with `ssh-host` lines is told once and offered Add Machine.** The parser ignores the lines and `ConfigWriter` keeps them. At the first launch after the upgrade a toast says that remote hosts are now machines, with an Add Machine button, and the Add Machine card lists those hosts first. A window with no server to add a machine shows the toast with Dismiss only. Nothing installs on its own: adding a machine copies a server to that host and starts it there, and an `ssh-host` line may name a bastion or a production box where that is unwanted. A one-shot ssh workspace had no install.

**Old host workspaces go with the layout's schema 2 migration.** The layout section's migration drops them when it reads a schema 1 document, so the deletion needs no `host` handling of its own. If the deletion lands first, it keeps `LayoutRestore`'s skip until schema 2 replaces it, since Codable would read an old host workspace as a local one at a remote path.

**Order.** Add Machine lands first, then the deletion, both before the release that ships machines. The deletion removes the Connect screen's use of askpass and the moved primitives' old homes, so it needs Add Machine merged. Main ships at every step: until the deletion, SSH hosts and machines sit side by side.

### Risks

- **A Mac that runs ZenTerm has its server as a login item, not in `~/.local/bin`.** The server's pipe looks only on `PATH` and in `~/.local/bin`, and a non-interactive ssh has neither the app's path. So adding the MacBook Air finds no server, installs a second copy, and `server restart` replaces the server under the Air's own app, which launchd then restarts. Settle it with ticket 3 below and one add against the Air.
- **`machine.exec` is slow and capped.** 80 ms and 16 at a time on this Mac; over ssh it adds a round trip. Settle it by measuring the branch probe and the ⌘P churn fan-out against the Air once ticket 5 lands, and by finding where the 75 ms inside the exec goes (the process sweep at its end is the first suspect).
- **A machine with no shell integration loses prompt marks.** Busy tracking, prompt jumps and `zen pane run`'s exit marks need it. The server section, and the Linux tickets, must install ghostty's shell integration beside the server.
- **`ssh.askpass` stays, for machine logins.** The zen section's verb table deletes it with the SSH hosts. Add Machine reuses it, and the app keeps its control socket for screen verbs, so the listener is there. The two sections must agree before either ticket lands.
- **The machine state has no event.** Polling `machine.list` works, as herdr-app shows, but costs a call every few seconds per window. The server section decides.

<details>
<summary>Evidence</summary>

- Verified: the server's foreground fact carries `pid`, `name`, `argv`, `cwd` and `password_input` (`zen-server crates/herdr-core/src/foreground.rs:12`), and relays it for a remote terminal (`remote.rs:595`). ZenTerm reads only `pid` and `password_input` (`Sources/ServerKit/TerminalForeground.swift:15`) and reads the rest from the local pid (`PaneIdentity.swift:31`, `ProcessIcon.swift:128`, `PaneCanvasController.swift:139`, `ToolFloatController.swift:346`, `WindowController.swift:2769`, `PaneWait.swift:101`).
- Verified: the server computes "at its shell" in `watch_foreground` (`foreground.rs:193`) and does not emit it.
- Verified: `pane.interrupt` calls `killpg` locally (`ControlResponder+Panes.swift:348`); the server has `terminal.interrupt` (`api.rs`).
- Verified: libghostty drops an OSC 7 whose host is not local (`vendor/ghostty/src/termio/stream_handler.zig:1572`).
- Verified: herdr-app reads a pane's folder from `foreground.cwd` on any machine and runs git through `hc exec --on` for another machine and directly here (`herdr-app/src/window.rs:2733`, `:5786`).
- Measured, isolated server session on this Mac: `git rev-parse` 6.3 ms directly, 80 ms median as `machine.exec` over a held socket (the server reported 75 ms inside the exec), 84 ms through the CLI. `MAX_RUNNING` is 16 (`exec.rs:22`).
- Verified: `TerminalServer.request` sends `ProcessInfo.processInfo.environment` with every run (`TerminalServer.swift:62`, `:299`), and `ShellIntegrationLaunch` points into this app's bundle (`ShellIntegrationLaunch.swift:5`). `terminal.run` with no argv starts the machine's own shell, over the core's own environment (`api/run.rs:239`, `platform/unix.rs:313`). `hello` reports no home, shell, OS or CPU.
- Verified: `machine add` logs in only at a terminal, and `login` sets `SSH_ASKPASS_REQUIRE=never` and refuses without a TTY (`cli/machine.rs:55`, `:104`; `machines.rs:210`). `machine.add` dials with `BatchMode=yes` (`machines.rs:265`). Install is a CLI step, not an RPC (`machines.rs:477`).
- Verified: herdr-app's add dialog and Settings > Machines (`herdr-app/defaults/mods/machine-add/main.js`, `defaults/frame/settings/main.js:700`). The server emits no event when a machine's state changes; herdr-app polls `machine.list` (`window.rs:822`).
- Verified: unknown config keys are dropped without a diagnostic (`GeneralConfigParser.swift:157`). The layout document holds `host` (`LayoutDocument.swift:12`) and `LayoutRestore` skips those workspaces (`LayoutRestore.swift:51`).
- Measured: the SSH host feature is 2,887 lines in `Features/SSH` and its Settings files, and 295 matching lines in `WindowController.swift`; its tests are 6,682 lines.
- Not run: the SSH and login tests. A full `swift test` build was not worth the load on a Mac in use; the reuse claims rest on reading each type's dependencies.

</details>

### Tickets (proposed)

1. **Report the shell flag and the machine facts** (zen-server, S, no dependency).
   - The `foreground` event and record carry `shell`, true when the terminal's own shell is in front, and the existing tests cover it for a shell, a job and a `-c` wrapper.
   - `hello`, `server.status` and `machine.list` carry `home`, `shell`, `os`, `arch` and `integration`, the last null until shell integration is installed there.
   - A remote machine's facts reach the local server's `machine.list` through the relay.
2. **Log in to a machine through askpass** (zen-server, S, no dependency).
   - `machine add --askpass` and `machine login --askpass` log in with no TTY, through the caller's `SSH_ASKPASS` with `SSH_ASKPASS_REQUIRE=force`; a test drives it with a fake askpass.
   - Without `--askpass`, both behave as today.
   - `machine add --json` reports `hc_missing` and `incompatible` without prompting when it has no terminal.
3. **Find ZenTerm's own server on a Mac, and never replace it** (zen-server, S, no dependency).
   - The pipe finds the server inside `/Applications/ZenTerm.app` when there is none on `PATH` or in `~/.local/bin`.
   - `machine install` and `machine update` refuse a Mac whose server is ZenTerm's login item, with an error kind the app can name ("Update ZenTerm on <machine>").
4. **Read foreground facts from the server** (zen-term, M, needs 1).
   - `TerminalSurface.foreground` carries `name`, `argv`, `cwd`, `atShell` and `passwordInput`; a direct pane fills it inside TerminalKit.
   - No chrome code reads a pid's arguments, session or parent; `ForegroundGroup` is gone and `ProcessArguments` keeps only argv parsing.
   - A server pane's folder follows `foreground.cwd`, and `pane.interrupt` sends `terminal.interrupt`.
   - A test feeds a `foreground` event for a pid that does not exist on this Mac and the tab chip, header and `pane.list` show its program.
5. **Run git and worktree work on the pane's machine** (zen-term, M, no dependency for this Mac; another machine needs the layout section's machine on a workspace).
   - `MachineCommand` runs through `Subprocess` for this Mac and `machine.exec` with `on` for another, and every `GitCommand`, `GitRepo`, `GitRepoStatus` and `WorktreeStore` caller goes through it.
   - `GitRepoStatus` keys by machine and folder, and branch and repo root come from `git rev-parse`.
   - A test runs the git status and worktree listing paths against a fake runner that records the machine and argv.
6. **Carry files with one script** (zen-term, S, needs 5).
   - `WorktreeCarry` and the pre-removal carried check run one script through `MachineCommand`, and the existing carry tests pass on this Mac.
   - No `FileManager` call remains in the carry or removal paths.
7. **Start a terminal from its machine's facts** (zen-term, M, needs 1).
   - `ShellLaunch` and `ShellIntegrationLaunch` take the machine's home, shell and integration folder; each machine's `shell` config key applies to panes on that machine.
   - A run sends only the chrome's variables, and a test asserts that no variable from the app's own environment is in the request.
   - `PathDisplay` names a remote home folder by its own name.
8. **Machines in Settings** (zen-term, M, needs 1).
   - Settings > Machines lists each machine with its name, target and state word, read from the server.
   - The machine form renames, logs in, updates and removes through the bundled CLI, off-main; Remove confirms with its consequence.
   - One window test drives the section's row to its form with a real event.
9. **Add Machine** (zen-term, L, needs 2, 3 and 8).
   - The Add Machine card suggests the Hosts in `~/.ssh/config` and its includes, and adds a typed target.
   - ssh's questions show in the card through `SSHLoginPrompt` and askpass, and a test answers a host key and a password through the control socket.
   - A missing or incompatible server asks before installing, and the install reruns add with no second login.
   - The login primitives and the emblem live in `Features/Machines` under machine names; the palette has Add Machine…, Log In to <machine> and Update <machine>.
10. **Remove SSH hosts** (zen-term, L, needs 9).
   - `Features/SSH`, the `ssh-host` key, Settings > Remote Hosts, the sidebar and picker host rows, `ssh:` addresses and the Connect screen are gone, with their tests, baseline entries and docs.
   - A config with `ssh-host` lines loads with no diagnostic, keeps the lines on write, and shows one toast with Add Machine at the first launch after the upgrade.
   - A layout document holding a host workspace restores without it, through schema 2's migration or, before it, the existing skip.

## zen and agent hooks

_Owner: zen investigator._

`zen` splits the way herdr splits its two CLIs. herdr agents orchestrate through `hc`, which talks to the core, and use `herdr-app do` only to change what the person sees, which needs a window. `zen` keeps one binary and one verb set, but each verb goes to one of two places: the machine's server for orchestration and layout, the app's control socket for the screen.

### How zen finds its server

- **zen reaches its server through `ServerConnection`, which runs the machine's `zenterm-server connect`.** Inside a pane the session is `$HC_SESSION`, which hc resolves to the same socket as `$HC_TERMINAL_SOCKET`, and zen sends `$HC_TERMINAL_ID` as the caller. The server sets `HC_TERMINAL_ID` and `HC_TERMINAL_SOCKET` in every terminal it runs, on every machine, and `HC_SESSION` when the core has one. Outside a pane the session is the flavor's of the ZenTerm build zen ships in. The executable is the one bundled with that build on a Mac, `~/.local/bin/zenterm-server` elsewhere. `$ZEN_PANE` and `$ZEN_CONTROL_SOCK` stop being how zen finds anything except the app.
- **zen's connection never restarts the server.** The app restarts a core that runs another build or generation. zen makes its `ServerConnection` with `restartsServer: false`, so a call never ends an app's panes, and a server it cannot speak to fails the call.

### Where each verb goes

| Verb | Goes to | Server call |
| --- | --- | --- |
| `hello` | server | The connection's own hello, plus zen's own version |
| `list` | app view, else server | With the app answering, its `view` verb: windows, workspaces and tabs by key with their titles and `active`, and each pane's token, address, placement, title, cwd, busy and agent. zen adds each pane's process, name and parent from `terminal.list` by address. The app answers the structure because the layout document trails it by up to 5 s (`LayoutRecorder.longestWait`), and the titles, cwd and agent state exist only in the app. With none, `terminal.list` joined with each machine's `zenterm` document, in one window with no `id` or `key`, no `active`, and each tab's key as its `id`. A terminal carrying `zen.place` that no document holds yet joins the tab its `zen.tab` names, else a tab in the workspace its `zen.workspace` names, else a workspace titled by its machine |
| `pane run` | server | `terminal.run` with `caller`, `name`, `cwd`, `outlive_parent`, `task`, and placement labels (below), then `pane.place` when the app answers, and `terminal.wait` from the start for `--wait` |
| `pane send` | server | `terminal.send` with `queue`, `set_aside`, `force`, `wait` and `caller` |
| `pane keys` | server | `terminal.keys`. zen maps `ctrl-a` to the server's `ctrl+a` |
| `pane interrupt` | server | `terminal.interrupt` |
| `pane read` | server | `terminal.read`. Works on a finished terminal. `pane run --wait` saves its `outputFile` from it |
| `pane get` | server | `terminal.list`, the pane mapped as `list` maps it |
| `wait` | server | `terminal.wait` with `children any/all`, `output`, `timeout` |
| `pane close`, `tab close`, `workspace close` | app, else server | With the app answering, the control socket as today, so a window's last tab still refuses and `w1.t3` still resolves. With none, `terminal.kill` of the pane's terminal, or of every terminal its tab or workspace holds in the document or labels, with their helpers, refused over running work unless `force`. Every app already closes a pane whose terminal ended |
| `pane split`, `tab new`, `workspace new` | server | `terminal.run` with placement labels. The app adopts it |
| `tab rename`, `workspace rename` | app, else server | With the app answering, the control socket as today. With none, a versioned write of the name in the workspace's layout document |
| `awake on/off/status` | server | `awake.on`, `awake.off` and `awake.status` on the caller's machine's server |
| `pane focus`, `tab select`, `workspace switch`, `workspace open`, `action` | app | Control socket, as today |
| `worktree list/create/remove` | zen | Run in `zen` on the pane's machine: git and the carry through `MachineCommand`, the workspaces file read there. `create --open` asks the app's `worktree.open`, and `remove` closes the worktree's tabs through the app's `worktree.close`, else through the layout document and `terminal.kill`, refused as the app refuses |
| `ssh.askpass` | deleted | SSH host workspaces are deleted |

- **`VerbRoute` is the one place zen picks a side** for a verb both can answer: the app while its control socket answers, so zen behaves as it does with a window open, else this machine's server. Close and rename record no parent, so the reason against a per-verb fallback below does not apply to them.
- **An app verb with no app says so and exits 3:** "ZenTerm is not running on this Mac. `zen pane focus` needs its window." On a Linux machine the message says the verb needs ZenTerm on a Mac. The worktree verbs run in `zen` itself, on the machine `zen` runs on, so they need no app there. A worktree verb on another machine's workspace is `refused`: run it in a pane on that machine.
- **The `zen work` verbs of the Agent work epic stay app verbs.** Moving them is not part of this stage.

### Making a pane with no app

- **zen creates the terminal, and an app places it.** This follows herdr-app: a terminal started with `hc` opts into the window with `herdr.space` and `herdr.tab`, and the app adopts it (`reconcile`, `window.rs:2632`). ZenTerm already adopts the same way with `zen.workspace` and `zen.tab` (`AppDelegate.placeOrphans`). zen never edits a pane tree.
- **Placement travels as one more label, `zen.place`:** `float`, `tab`, `workspace`, `right:<address>` or `down:<address>`. `zen.tab` names the tab for a float or split, `zen.workspace` the workspace for a tab. `workspace` opens a new unconfigured workspace at the terminal's folder under its `zen.workspace` key, named by `zen.title`, or joins that workspace once one Mac has made it. It never joins a configured workspace by folder, as `workspace.new` never does. zen reads both from the caller's own labels when `--pane` is absent, so a helper opens beside its parent. The float-or-tab default is the one the app's deleted `pane.run` used.
- **Adoption writes the layout document.** Whichever app adopts the terminal writes the pane into the document of the machine whose workspace holds its tab, the terminal's own machine except for a helper float under a parent elsewhere, through `LayoutSync`'s versioned `doc.set`. Every attached Mac adopts the same terminal into the same tab, since `zen.tab` names it, and a Mac that loses the race merges by tab key and keeps one Mac's whole tab, so the document holds the terminal once. For `tab`, zen sets `zen.tab` to a key it mints, and the adopting app uses it as the new tab's key, or joins that tab when it is open. A `float` or split whose `zen.tab` tab has not reached this Mac waits for a layout to bring it. Only the Mac the terminal runs on decides the tab is gone: its own document is current, holds every change that Mac made, the document holding the terminal's `zen.workspace` lacks the tab, or with none holding it every added machine's document is read and current and lacks it, `LayoutRecorder.longestWait` after the terminal was first seen. It opens the terminal as a new tab under a key hashed from the gone one, in its `zen.workspace` when the document holds it, else the document's first workspace, else Recovered. Every other Mac joins that tab once the document brings it. A terminal on a machine where no app runs stays unplaced when its tab is gone. Another machine's terminal with no `zen.tab` opens no tab, since each Mac would key it its own way.
- **An answering app places the terminal at once.** zen sends `pane.place` with the terminal's address, the app adopts it through `OrphanPlacer` as it adopts any unshown terminal, and answers its token. A refusal ends the terminal. zen builds the launch itself: this machine's `shell` key, read through `ConfiguredShell` in `ServerKit`, the shell integration, the server's `bin` fact on `PATH`, and the caller's `ZEN_SOCK`.
- **With no app attached, the terminal runs and zen drives it fully.** `run`, `wait`, `send`, `read` and the parent notes all work. The pane appears when an app next attaches. This departs from "layout commands write the document" for verbs that create a terminal: zen writes only labels, so the app stays the one writer of pane trees. Renames are the only document writes zen makes, because no terminal carries them.
- **Every app adopts every machine's terminals that carry `zen.place`,** into that machine's workspaces only, except a `float`, which joins the tab its `zen.tab` names on any machine. A terminal another Mac's pane runs carries no `zen.place`, so it reaches this Mac through the document, not adoption. Workspace and tab keys are UUIDs, so labels need no machine prefix, where herdr-app qualifies its ids (`mirror::qualify`).
- **A pane keeps its id on every Mac.** A pane another Mac adds, by adoption or through the document, takes the token its terminal's `zen.pane` label carries, unless a live pane here holds it. Sidebar order, and whether each drawer and pane float shows, stay per Mac.

### Parents, names, waits and messages

- **The server owns the parent tree.** `terminal.run` with `caller` records the parent, and it holds across machines: a child on `air` records the Mac's terminal as its parent. The server's notes, `wait --children` and parent-lifetime rules replace the app's. The app stops recording `name`, `parent` and `outlive-parent` in `LayoutDocument` and reads them from the terminal record.
- **A name is unique among the caller's live terminals,** as the app's names were. `--replace` closes the caller's terminal of that name, then runs.
- **A pane is addressed by its terminal address:** `t7`, `air/t7`, or a name. A number is still accepted. zen resolves it through the `zen.pane` label on the local server, among the terminals whose `zen.started-by` label is that server's core id, so a script that passes `$ZEN_PANE` keeps working and never reaches a pane another Mac's app numbered.
- **The envelope and notes keep zen's words.** zen-server brands the tag and the commands it names, as it brands the executable: `<zen from="t7 lead" reply="zen pane send --pane t7 --enter">`, and notes that say `zen pane read --pane t7`. ZenTerm installs no `hc` on the PATH, so a note that names `hc` names a command the agent cannot run.
- **`--task` moves into the server.** hc sends a first task only for a template (`templates.rs`). `terminal.run` gains `task` for any program, with the answer `zen pane run` prints: `sent`, or `blocked`, `not_ready`, `no_status`. A bare wait on one terminal follows its pending launch task, so it does not answer on the program's startup report.
- **Draft holding is the server's.** It sees every key a viewer sends, so its hold covers every Mac. The Claude Code Ctrl-S set-aside, which sends into a person's idle draft after 60 seconds, has no server counterpart. It moved to zen-server: zen sends `set_aside: "ctrl+s"` for a Claude Code task, and the server presses it over a draft still there.

### Machine targets

- **`--machine <name>` sends `on`, and an address `air/t7` passes through.** This follows hc's `--on` and address form. The name is one the caller's server has added. A machine's server knows only the machines added on it, so an agent on `air` reaches the Mac only when `air` has added the Mac.
- **A helper on another machine opens under its parent.** A `zen pane run --machine air` that would open a float here opens as a float in the caller's tab, wherever that tab lives. Any other run, `--tab` or `--outlive-parent`, labels a new tab in the workspace of `air`'s document whose folder holds the run's folder, the deepest first, else a new workspace at that folder through the `workspace` placement, never a workspace configured for another folder. With no folder there it carries no placement labels and runs unshown, and the answer says `unshown`. It carries no `zen.pane`, since a token minted here may be a live pane's there, so each app that places it numbers it. `--split` and `--pane` do not combine with it.
- **Its folder is a folder there.** `--cwd` starts with `/` or `~/`. Without it, the run starts in the caller's folder when a workspace there holds it, else in that machine's home.
- **The caller is its parent across machines.** `terminal.run` takes `caller` with `on`, the server grants the child's machine the calls back to that parent, and the child's notes come back to it. A pane the app opens on another machine with a parent here sends its parent the same way, so it ends with that parent unless it outlives it.
- **`zen machine ls`** prints `machine.list`. Adding and removing machines stays in the app's Add Machine.

### zen on every machine

- **`zen` ships for Linux beside the server,** built from the same Swift sources with the static Linux SDK and installed with `zenterm-server` by the Linux install tickets. Agents on every machine use the same `zen`, the same skill and the same verbs. This departs from herdr, whose agents use `hc` everywhere, because ZenTerm's agents already speak `zen` and its envelope.

### Agent hooks and the skill

- **`zen context` prints the agent's session context:** where it runs, its machine, and when it is a helper, its parent and how to report. Claude's `zenterm-context.sh` and Pi's `zenterm.js` become one call to it, `zen context --agent claude` or `--agent pi`, which words the few lines that differ. They stop parsing JSON with `plutil`, which does not exist on Linux. A helper whose parent runs on a Mac that added this machine names that parent as this machine's server does, `<that Mac's name>/t1`, or `<that server's id>/t1` when that name was taken here as it connected. The server keeps the parent by the id, so a Mac that comes back under another name keeps its helpers. The server lists no terminal of the machine that dialed it, so zen fetches the caller's parent with `terminal.get`, which the parent's grant allows.
- **The hooks gate on `$HC_TERMINAL_ID`,** not `$ZEN_CONTROL_SOCK`, so they run in a pane on any machine and with no window open.
- **The zen skill is rewritten for addresses, `--machine`, and the verbs that need the app.** `zen setup claude` and `zen setup pi` run on each machine. The Linux install runs them when the Mac has them set up.

### Compatibility and cutover

Cut over in one release. Two parent trees cannot run side by side: a child the app started would not answer the server's `wait --children`, and a note would come from one tree but not the other. A server fallback per verb would split them.

| Keeps its output | Changes |
| --- | --- |
| `zen pane read` text, `--since-task` included once the server reads since a task | `token` and `parent` stay integers, read from `zen.pane`; `address` and `parent_address` add the terminal addresses |
| Exit codes 0 to 6 for every verb and wait | `outputFile` is gone: read the finished terminal |
| `zen hello` and `zen --version` | `list` without an app has one window with no `id` or `key`, no `active`, and tab keys as tab ids |
| `pane send` printing `{"queued":true}` | The envelope's `from` and `reply` carry addresses |
| Numbers as pane arguments | Names are unique per server, not per parent |
| App verbs, on the Mac that runs the app | App verbs fail with exit 3 and a message where no app runs |

Pane JSON keeps `token` and `parent` as integers so a script or hook that reads them keeps working, and the hooks accept `parent_address` when `parent` is absent, as for a parent on another machine.

A shell that outlives the cutover holds `$ZEN_PANE` and `$ZEN_CONTROL_SOCK` from before. Its `zen` still reaches the app, and a number still resolves through the `zen.pane` label.

### Tickets (proposed)

1. **zen-server: brand the message tag and the commands notes name.** zen-server, S. No dependency.
   - A ZenTerm Server build wraps messages in `<zen from=… reply="zen pane send --pane <address> --enter">`, and its notes name `zen pane read`.
   - An upstream build still writes `<hc>` and `hc read`, held by a test.
2. **zen-server: `task` on `terminal.run` for any program.** zen-server, M. No dependency.
   - `terminal.run` with `task` sends it once on the first `idle` or `done` report and answers `sent`, else `blocked`, `not_ready` or `no_status` after the ready timeout.
   - `wait --children all` counts a child with a sent task as working until its turn moves on, as a template's does today.
3. **zen-server: read since the last task or message.** zen-server, S. No dependency.
   - `terminal.read` with `since: task` returns output from the last `task` or `send`, with `truncated`.
4. **zen-server: the Claude Code draft set-aside, if kept.** zen-server, M. No dependency. zen question 3.
   - A send into Claude Code with a person's idle draft lands after 60 seconds with no key, and the draft comes back.
5. **zen-term: zen speaks to its machine's server.** zen-term, L. Depends on 1 to 3.
   - In a server pane, every verb in the server rows of the table runs with no window open, verified against an isolated session.
   - A number resolves through `zen.pane`, and an address or name passes through. Output carries addresses.
   - App verbs exit 3 with the message above when no app answers.
   - `docs/control-protocol.md` describes both paths, and the `ControlProtocol` verbs the server took are deleted from `ControlResponder`.
6. **zen-term: the app adopts zen's terminals on every machine, with placement.** zen-term, M. Depends on 5 and the layout section's document subscription.
   - A terminal labeled `zen.place=right:<address>` opens as a split of that pane, and `float` and `tab` open as today.
   - A terminal on `air/` with a `zen.tab` label opens in that tab on every attached Mac, and the document holds it once.
   - An adopted pane shows its name and parent from the terminal record. `LayoutDocument` holds no name, parent or outlive-parent.
   - A pane another Mac adds keeps the token its terminal's `zen.pane` label carries.
7. **zen-term: `--machine` and `zen machine ls`.** zen-term, S. Depends on 5.
   - `zen pane run --machine air` opens a helper on `air` whose parent is the caller, and `zen wait` on it answers its exit code.
8. **zen-term: `zen context`, and the hooks and skill on the server path.** zen-term, M. Depends on 5 and 7.
   - The Claude and Pi hooks print the same context in a pane on this Mac with no window open, and in a pane on another machine.
   - Neither hook calls `plutil`. The shipped digests are updated, so an old hook upgrades.
   - The skill names addresses, `--machine`, and which verbs need the app.
9. **zen-term: build `zen` for Linux.** zen-term, M. Depends on 5. zen question 1.
   - `bin/release` builds a static `zen` for x86_64 and arm64 Linux, and it runs `zen hello` against a Linux server.
   - The Linux install ticket copies it beside `zenterm-server`.

<details>
<summary>Evidence</summary>

- **Verified by a spike** (`scratchpad/stage3/zen-spike/spike.sh`, ZenTerm Server 0.1.22, sessions `zs3mac` and `zs3air` under `/tmp/zs3z`, both stopped after):
  - A terminal the server runs gets `HC_TERMINAL_ID=t1`, `HC_TERMINAL_SOCKET=<session socket>` and `HC_SESSION`. The remote terminal on `air` got `air`'s own socket and session.
  - `terminal.run` over a raw socket with `caller: t1` and `labels: {zen.workspace, zen.tab}` answered `parent: "t1"` and both labels. No hello was sent.
  - `zenterm-server run --bg` typed inside the pane recorded `parent: t1` from the inherited environment.
  - `machine add --via "sh -c" --session zs3air` connected. `terminal.run` with `on: air` and `caller: t1` answered `air/t1` with both labels and `parent: t1`. `air`'s own listing shows the parent as `<mac core id>/t1`.
  - No note reached the parent when the child exited, because the parent ran `sh`, not an agent. The server notes only an agent that reports status (`notes.rs:150-161`). Unverified for an agent parent across machines.
  - `terminal.run` takes `labels` as a map. A list of pairs is `invalid_params`.
- **Verified in code:**
  - The server sets `HC_TERMINAL_ID` and `HC_TERMINAL_SOCKET` in `zen-server/crates/herdr-core/src/api/run.rs:216-217`, and `HC_SESSION` at `run.rs:255-256`. hc reads the caller at `client.rs:288-292`.
  - The app places an unshown terminal by `zen.tab` as a float, then by `zen.workspace` as a tab, then by token or folder: `AppDelegate.swift:552-565`, `WindowController.swift:3365-3388`, `LayoutRestore.swift:135-149`. It skips another machine's terminals at `TerminalServer.swift:157-158`. An adopted pane gets only `cwd`, address and token, so no name or parent.
  - herdr-app adopts terminals labeled `herdr.space` and `herdr.tab` (`herdr-app/src/window.rs:2632-2672`, `6080-6088`). Its skill sends orchestration to `hc` and screen changes to `herdr-app do` (`herdr-app/src/SKILL.md`). herdr's TUI CLI takes `--machine` and never falls back to local (`herdr/skills/herdr/SKILL.md`).
  - hc's tag and notes name `hc` (`notes.rs:96`, `155-161`). ZenTerm Server builds set `HC_ALIAS=` (`zen-server/scripts/zenterm-server:14`), so no `hc` is installed.
  - hc sends a first task only through templates (`templates.rs:173`). No Ctrl-S set-aside exists in `input.rs`.
  - `zenterm-context.sh` gates on `$ZEN_CONTROL_SOCK` and reads JSON with `plutil` (`Sources/AgentSetup/Claude/zenterm-context.sh:4,10`).
- **Verified:** the server's draft hold sees keys from every viewer. `ServerPaneSendTests` types a draft through a second viewer, and through another Mac's server relaying its viewer, and a queued send answers `queued` and goes in after it. A relayed key reaches the far server as a viewer's `DATA` frame, which its draft gate counts. Whether its hold rules match `pane.send`'s in every case is unknown. Settle it in ticket 5 by running the `pane.send` cases against the server.
- **Unknown:** whether the Swift static Linux SDK builds `zen` and its `ServerKit` dependency. Settle it with a build in ticket 9 before the Linux install tickets.

</details>

## Tickets

The sections above, merged, deduplicated and put in order. Sizes are agent work: S is under a day, M is one to two days, L is three to five days. Each ticket is one PR in one repo. The done-when lines are in each section's own ticket list.

Stage 3 splits into two milestones. **3a, Machines** covers every Mac. **3b, Linux server** comes after it.

### 3a: Machines

**Server foundations (zen-server).** These are independent, so they can run in parallel.

| # | Ticket | Size | From |
| --- | --- | --- | --- |
| 1 | Emit a machine event, and list machines in the event snapshot | S | Server 1, Layout 1 |
| 2 | Let a client opt out of the loss text in relayed streams | S | Server 2, replaces Layout 2 |
| 3 | Report the build commit | S | Server 3 |
| 4 | Report machine facts: home, shell, OS, CPU and integration | S | Machine 1 |
| 5 | Log in to a machine through askpass, with no TTY | S | Machine 2 |
| 6 | Find ZenTerm's own server on a Mac, and never replace it | S | Machine 3 |
| 7 | Say `zen`, not `hc`, in message tags and notes | S | zen 1 |
| 8 | Accept `task` on `terminal.run` for any program | M | zen 2 |
| 9 | Read since the last task or message | S | zen 3 |

**Layout sync (zen-term).** These run in order, after server ticket 1.

| # | Ticket | Size | Needs |
| --- | --- | --- | --- |
| 10 | Hear doc and machine events, and write documents with a version that throws `conflict` | S | 1 |
| 11 | Layout schema 2, with migration and view memory keyed by tab | M | 10 |
| 12 | Merge on conflict: reread, merge by workspace and tab, retry | M | 11 |
| 13 | One document per machine, with a per-Mac copy | M | 12 |
| 14 | Apply another writer's change live, keeping existing surfaces | L | 13 |
| 15 | Keep an offline machine's workspaces in place, dimmed, with panes that never close on a lost line | M | 13, 2, 16 |
| 16 | Group the sidebar by machine, one Workspaces section each, and remove the Remote Hosts section | M | 13 |
| 17 | New Workspace on a machine | M | 16 |

**Facts from the right machine (zen-term).** These run in parallel with layout sync.

| # | Ticket | Size | Needs |
| --- | --- | --- | --- |
| 18 | Read foreground facts from the server, not local pids | M | 4 |
| 19 | Run git and worktree work on the pane's machine through `MachineCommand` | M | |
| 20 | Carry files with one script | S | 19 |
| 21 | Start a terminal from its machine's facts | M | 4 |
| 22 | Redial on wake, on a network change and on Reconnect | S | 1 |

**Machines in the UI (zen-term).**

| # | Ticket | Size | Needs |
| --- | --- | --- | --- |
| 23 | Machines in Settings | M | 4, 10 |
| 24 | Add Machine | L | 5, 6, 23 |
| 25 | Remove SSH host workspaces | L | 24, and lands before the release that ships machines |

**zen on the server (zen-term).**

| # | Ticket | Size | Needs |
| --- | --- | --- | --- |
| 33 | Remove the `session-persistence` key, with one notice on upgrade | S | |
| 26 | `zen` talks to its machine's server | L | 7, 8, 9, 33 |
| 27 | Adopt terminals on every machine, with placement, name and parent from the server | M | 14, 26 |
| 28 | `--machine` and `zen machine ls` | S | 26 |
| 29 | `zen context`, and the hooks and skill rewritten | M | 26, 28 |

### 3b: Linux server

| # | Ticket | Repo | Size | Needs |
| --- | --- | --- | --- | --- |
| 30 | Install Linux from the app's bundled payload: binary, terminfo and shell integration | zen-server | M | 3a |
| 31 | Build the Linux payloads and ship them in the app | zen-term | M | 30 |
| 32 | Build `zen` for Linux | zen-term | M | 26 |

### Totals

33 tickets: 13 S, 16 M and 4 L. 3a has 30 and 3b has 3. In Linear, tickets 1 to 32 are ZEN-1095 to ZEN-1126, and ticket 33 is ZEN-1127. 

### Settled between sections

- `ssh.askpass` stays, for machine logins. The zen section's table deleted it, but Add Machine answers SSH's questions through it.
- Server ticket 2 replaces the layout section's "close relayed streams on line loss". The server already resumes the same stream on reconnect, and closing it would throw that away.
