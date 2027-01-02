# Talking to ZenTerm Server

`ServerKit` is the client. `TerminalServer` in `TerminalKit` is the app's one connection. The app sees terminals, never the protocol. The server's own rules are in its repo, `zen-server`.

## Machines

- **The app talks only to this Mac's server.** That server dials the others and passes their terminals on, each address starting with the machine's name: `air/t7`.
- **Never use a pid from a terminal.** It may belong to another machine.
- **A machine has an id and a name.** Names change. Keep the id, and resolve the name only to show it or to start a pane.
- **Each Mac names machines its own way.** A saved layout stores a terminal on another machine as `<server id>/<terminal>`. Use `LayoutDocument.seen` and `stored` to change between the two.
- **A machine that doesn't answer has told you nothing.** Its terminals missing from a list is not proof they ended.

## The connection

- **Every call has a deadline,** set past the server's own in `ServerCallDeadline`. A new method needs one.
- **A lost link reconnects on its own,** and a pane never ends because of one. Keys typed meanwhile are held, then sent in order.
- **Some held keys are dropped on purpose:** after two minutes, past the last 1 MiB, and when the server replaced the program. Otherwise old typing lands in a new shell. For a machine that is away, the server holds them and the app never does.
- **Close every connection before stopping a server.** An open one starts it again.
- **The app restarts a server that isn't the one it ships,** once per connection, and never on a reconnect. It compares the running file, not only the version. `zen` never restarts one, since that would end an app's panes.
- **A server of another protocol generation fails the connection.** Don't restart it later in the run, because another app may have moved it on purpose.
- **The chrome may use only a few `ServerKit` types.** `bin/lint` names the ones it refuses.

## Starting and ending a terminal

- **Closing a pane ends its program. Quitting, or closing the last window, only detaches.** A detached link must never end its terminal, even with an attach still in flight.
- **A tool float is the exception. It ends with the app and with the last window.** Scratch is kept for its tab.
- **Quit and End Programs kills each terminal.** Stopping the server would bring them back at its next start.
- **A kept terminal comes back after a reboot or crash.** A program that exited by itself doesn't. A `zen pane run` job that closes on exit isn't kept.
- **The server adds no shell integration.** The core's `shell_integration_launch` does, for the shell and system of the machine it runs on. macOS's own bash is too old for it and runs plain.
- **A pane on another machine gets none of this Mac's socket variables.** They would name the wrong app.
- **Attach at the pane's real size.** The server paints hard line breaks, so a wrong size splits long lines for good.
- **The pane tells the server its colors,** so the server can answer a program's question with no pane open.

## Who owns what on a terminal

A pane's token, name, parent and placement are labels on its terminal: `zen.pane`, `zen.name`, `zen.parent`, `zen.place`. Every Mac reads the same ones. The saved layout holds them only for a pane with no server terminal.

Two Macs can hand out the same token on one server. `zen.started-by` tells them apart.

## The saved layout

Each machine's layout is a document on its own server. This Mac writes every added machine's too.

- **It holds no view state.** Which window shows what, focus, and open drawers stay on this Mac (`LayoutViewMemory`).
- **Restore before you record.** Otherwise the first write replaces a layout nobody read.
- **A field an older app can't ignore raises `LayoutDocument.currentSchema`.** An app never writes a document with a newer schema than its own.
- **The base of a merge is what this Mac last captured, never the merged result.** So a merge sees only this Mac's own changes.
- **An incoming layout is never written back.** Nothing closes before its new place holds it.
- **A pane another app has named but not started is left alone.** Its writer starts it.

## Terminals with no pane

`OrphanPlacer` gives a pane to any live terminal that has none. Events say when to look. The list says what runs.

- **Skip one the app has asked to end.** It stays in the list until its program exits.
- **On another machine, compare addresses, never tokens.**
- **Another machine's terminal is placed only when it carries `zen.place`.**
- **Only the machine a terminal runs on decides that its tab is gone,** and only with every layout up to date. Deciding early makes a second tab on every Mac.

## Dev builds

A dev build runs a server of its own, named for the build, and never touches the installed app's. Removing its worktree ends that server. `ServerIdentity` picks the name.

`bin/measure-server-budgets` measures speed, echo, attach time and memory against fixed limits.
