## Set up zen in an agent it has no setup for

`zen setup claude`, `zen setup pi` and `zen setup agy` set up those agents. For
any other, do these steps in its own config, then run the checks. Ask the user
before you change their config.

### 1. Install the skill

```sh
mkdir -p <skills folder>/zen
zen guide skill > <skills folder>/zen/SKILL.md
```

Use the folder your agent loads skills from. With no skills, put the text below
its frontmatter in the instructions your agent always reads. Don't rewrite it:
its rules protect the user's other work. After a ZenTerm update, reinstall the
skill or refresh the text you copied from `zen guide skill`. The guides it
names come from `zen`, so they need no update.

### 2. Load the context when a session starts

Run `zen context` from a session start hook, an extension or a plugin, and add
what it prints to the session. Run it only when `$HC_TERMINAL_ID` is set, which
is true in a ZenTerm pane on any machine. Give it 5 seconds, and start the
session without it when it fails. With no hook, tell the agent in its
instructions to run `zen context` first.

### 3. Let zen reach its sockets

`zen` talks to the local sockets `$HC_TERMINAL_SOCKET` and `$ZEN_CONTROL_SOCK`.
A sandbox that blocks them blocks `zen`. Ask the user to allow `zen` there. Never
turn a sandbox off or widen a permission yourself.

### 4. Report status

`zen wait`, the Agents list and the guard on permission prompts read the agent's
own OSC 7501 reports. Check whether your agent sends them:

```sh
zen pane run --name probe -- <agent command>
zen pane get probe        # agent.status is there once it has reported
zen pane close probe
```

Start it the way the user does, not in a mode that prints one answer and exits,
which may report nothing. Until your agent reports its own status, the panes it
starts open as tabs in the user's window, not under yours, so tell the user
before you start one and close it after.

If it sends none, print one to the terminal from a hook or an extension at each
change. `state` is `idle`, `working`, `done`, `blocked` or `error`, and `kind`,
with `blocked`, is `permission`, `question` or `auth`:

```sh
printf '\033]7501;state=blocked:kind=permission:app=<agent name>\033\\' > /dev/tty
```

Without reports, panes and pages still work. `zen wait` can't tell when the agent
stops, its first task may not be sent, and nothing stops another agent from
typing into its permission prompt.

### 5. Check it

Start a new session of the agent in a pane, and confirm each of these:

- `zen list --pretty` answers from its shell tool.
- Asked which pane it is in, it gives the pane `zen context` prints.
- Asked to run the tests, it reads `zen guide run`, then uses `zen pane run`.
- Asked to start a helper in another worktree, it reads `zen guide helpers`
  and uses `zen pane run` with `--cwd`, without `--tab`, `--split` or
  `--outlive-parent`. `zen list --pretty` shows the helper as a float.
- `zen pane get <its pane>` shows `agent.status` as `working` during a turn and
  `done` or `idle` after it.
- `zen pane run --name check --task "Reply with ok." <agent command>` sends the
  task, and `zen wait check --timeout 600` answers `stopped`. If it answers
  `message`, the helper sent you its reply first: wait once more.
- Close every pane you started for these checks.

Tell the user which checks passed, which failed, and what you changed.
