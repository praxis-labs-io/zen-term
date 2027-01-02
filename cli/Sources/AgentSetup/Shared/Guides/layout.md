## Where you are

- `zen context` prints where you run: your pane, your machine, and as a helper,
  your parent and how to report to it.
- `$HC_TERMINAL_ID` is the terminal ID on the server where your shell runs.
  `$ZEN_PANE`, when set, is the local integer nav token. An optional pane
  target defaults to your pane.
- Use the terminal address from `zen context`, `zen list --pretty` or
  `zen pane get --pretty` to target a pane. `zen list --pretty` marks your
  pane `you`. In JSON from `zen list` or `zen pane get`, use `address` before
  `token`. For a helper's parent use `parent_address` before `parent`.
  `zen pane get` also shows the helper's `name`.
- Sizes are in points. `zen list` gives each tab its canvas `size`, and each
  pane on screen its `bounds` in that canvas, origin top left, or in the window
  for a drawer or float (`bounds_in`). `zen pane get` adds its tab's `canvas`.
- `zen pane resize <pane> --width 0.25` sizes a pane to a quarter of its tab's
  canvas, and `--width 440pt` to 440 points (`--height` for down), as far as
  the panes beside it allow, and keeps focus where it is. For a page's own size,
  see `zen guide pages`.
- A terminal address is `t7` here or `air/t7` as this machine reaches it on
  `air`. Pane targets also accept a name (`tests`) or a numeric token (`31`).
  Close, send, keys and interrupt take a name only for a pane you started.
  Use the token for a page or any pane without an address.
- A tab is `w1.t3`. A workspace is its folder (starting with `/`, `~` or `.`)
  or its title.
- Use `--pane` to pass a pane target. `read` and the page verbs also accept a
  positional target. `zen pane read dev` and `zen pane read --pane dev` are
  the same.

## Panes, tabs and workspaces

```sh
zen pane send --pane 31 --enter "npm test"   # paste it, then press Return
zen pane send --pane 31 --enter - < message.md
zen pane split --dir down                    # prints the new pane's address
zen pane interrupt tests                     # Escape to an agent, SIGINT otherwise
zen tab new
zen workspace open ~/code/app
```

Use `zen pane drawer bottom`, `zen pane drawer right`, or `zen pane scratch` to start or reuse the slot in a tab. They require the ZenTerm app and return the terminal address. Pass `--tab <id>` or `--workspace <id>` to pick the tab, and `--focus` to show the pane. Pass a command after `--` only when the slot is empty. A drawer or Scratch holding a page refuses until that page closes.

## Close panes

- A close or remove refuses when it would stop running work or lose files, and
  prints what it would end. Pass `--force` only when the user asked for that.
  A helper you started closes without it.
- When a close of your own pane refuses, read what it says it would stop.
  Interrupt that work with `zen pane interrupt` and close again. `--force` is
  still the user's to ask for.
- In tests and experiments, never run a `zen` verb that changes the app
  (`focus`, `interrupt`, `close`, `send`, `keys`) against a pane you did not
  open. Open your own pane for the experiment.

## Worktrees

```sh
zen worktree list
zen worktree create my-branch    # --open also opens it as a workspace
zen worktree open my-branch      # opens one that exists, behind the view
zen worktree remove my-branch
```

- They work on the workspace of the machine your pane runs on. For a
  workspace on another machine, run them in a pane there.
- Use `zen worktree` instead of `git worktree` or your own worktree tool, so the
  worktree gets the workspace's files and the user can open it from the
  workspace picker. Pass `--open`, or run `zen worktree open`, only when asked to
  open it.
- `open` and `remove` take a branch, the worktree's folder name or its folder.
  `open` on a worktree that is already open prints the open workspace.

## Verbs that need the app

These change what the user sees, so they need ZenTerm running on this Mac,
and exit 3 without it: `zen pane focus`, `resize`, `move`, `arrange`, `dock`, `drawer`, `scratch`,
`open`, `navigate`, `eval`, `console` and `snapshot`, `zen tab select` and
`zen tab move`, `zen workspace switch`, `zen workspace move`,
`zen workspace open` and `zen action`. A page
lives only in the app, so `read`, `get` and `close` on one need it too.
In a pane a Mac's app started on another machine, `open`, `navigate`, `eval`,
`console`, `snapshot` and `resize --viewport` use that Mac's app, so they need
none on this machine.

The rest run on this machine's server, with or without a window:
`zen pane run`, `split`, `send`, `keys`, `interrupt`, `read` and `get`,
`zen tab new`, `zen workspace new`, `zen wait`, `zen list`, `zen machine ls`,
`zen awake` and `zen context`. `zen pane close`, `tab close`, `workspace close` and the
renames go through the app when it runs, else the server. `zen worktree` runs
git on this machine itself, so it needs no app either, except `zen worktree open`,
`--open` and `--focus`. With no app,
`zen list` shows one window, and `zen tab new` outside a pane needs
`--workspace`.
