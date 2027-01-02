## Run a command in a pane

Run slow builds and tests, and anything that doesn't exit on its own (a dev
server, a watcher, an app launcher), in a pane of its own. Run from your pane,
it opens in a hidden float that the user opens from your row in the Agents
list. Run from a plain shell, it opens in a tab behind the one showing.

```sh
zen pane run --name tests --wait --pretty --timeout 600 -- swift test   # waits, prints why it ended
zen pane run --name dev --wait --output "ready on" --pretty --timeout 600 -- npm run dev   # answers once that text prints
zen pane run --name watch -- npm run watch   # no ready line, so no --wait
zen pane read --pane dev --lines 40          # its output, instead of restarting it
```

- Name every pane after what it runs (`dev`, `tests`), so the sidebar and
  `zen list` read clearly. A name reaches your pane before another session's.
  `zen pane close`, `send`, `keys` and `interrupt` find only yours by name, so
  use the address for any other. Before starting something long-running,
  check `zen list` for a pane of yours already running it, and use that one.
- To restart one, run it again with `--replace`: it closes your pane of that
  name and starts the new one with the name.
- Start a server with `--wait --output` in the same command, and only with text
  you have seen it print. A separate `zen wait --output` matches only text
  printed after it begins, so it misses a ready line printed before. If the
  wait times out, read `zen pane read --pane <name> --lines 40` before waiting
  again: the line may already be on screen.
- Start a watcher, or anything else with no ready line, with plain
  `zen pane run --name <what it runs> -- <command>` and no `--wait`.
- With `zen_watch` active, launch ordinary commands without `--wait` and end your
  turn for exit notices. Use `--wait` at launch for a ready line or the output file.
- For sign-in with `zen_watch`, pass the numeric page token and callback path,
  then end your turn without `zen wait`.
- The command must show its output in the pane as it runs, so the user sees it
  working. Never filter it through `tail` or `grep`, or redirect it only to a
  file. To also save it, run
  `bash -o pipefail -c '<cmd> 2>&1 | tee <file>'`, which keeps the command's
  exit code instead of `tee`'s in any shell. Some tools buffer when piped, so
  use their unbuffered mode, or `script -q <file> <command>`, when live output
  matters. Read the result in the wait's answer, the file or `zen pane read`.
- Quote a pane command containing `;` or `|` as one argument. Run the wait itself
  on its own: a pipe or another command after `;` can hide the wait's exit code.
- The pane starts in your shell's current folder, so don't prefix the command
  with `cd`. `--cwd <folder>` starts it somewhere else.
- The pane closes when its program exits. A wait still answers with its exit
  code and last lines, and `zen pane run --wait` alone adds an output file with
  its last 2,000 lines. Read that file for anything above the last lines
  instead of running the command again. `--keep` leaves the pane open at a
  shell, with no file, and a wait there can end with no exit code.
- A pane you start closes with your pane, and a float also closes when you
  exit, even if your pane stays open. Run servers, watchers and builds in a
  float under you by default, so the user opens them from your row. Use
  `--outlive-parent`, which opens a tab instead, only when the user asks for
  one or the command has to keep running after you exit. `--tab` opens a tab
  without that.
- Leave a server running when your turn ends unless asked to stop it.
