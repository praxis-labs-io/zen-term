---
name: zen
description: Use the zen CLI to list and control ZenTerm panes, start helper agents and long-running commands, wait for results, and show pages in a web pane.
---

# zen

Use this skill in a ZenTerm pane. `$HC_TERMINAL_ID` is the terminal ID on the server where the shell runs. The SessionStart hook gives you your pane and machine, and your parent if you are a helper. Run `zen list --pretty` before starting work to see the panes already running. Use `zen --help` and `zen help pane run` for the installed CLI's arguments.

## Antigravity tools

- Call `run_command` with `WaitMsBeforeAsync: 1500` for `zen` commands. If the call goes async, collect its result before retrying.
- Run `zen` commands with `BypassSandbox: true`, since `zen` talks to ZenTerm's local sockets outside Antigravity's sandbox. A session launched with `zen agy` allows `command(zen)` for that pane without prompting; plain `agy` may ask for approval.
- A workspace trust prompt belongs to the person using Antigravity. Ask with `ask_question` if they need to trust a workspace. Leave their `trustedWorkspaces` settings to them.

## Panes and helpers

- Use the pane's terminal address, such as `t7` or `air/t7`, to target it. `zen context`, `zen list --pretty` and `zen pane get --pretty` show the address when present. Pane targets also accept names and numeric tokens.
- `$ZEN_PANE`, when set, is the local integer nav token. Use the token for a web pane or any pane without an address. An optional pane target defaults to your pane.
- In JSON from `zen list` or `zen pane get`, use `address` before `token`. For a helper's parent use `parent_address` before `parent`. `zen list --pretty` marks your pane as `you`. `zen pane run` and `zen pane split` return the new terminal's `address`.
- Use `zen pane drawer bottom`, `zen pane drawer right`, or `zen pane scratch` to start or reuse the slot in a tab. They require the ZenTerm app and return the terminal address. Pass `--tab <id>` or `--workspace <id>` to pick the tab, and `--focus` to show the pane. Pass a command after `--` only when the slot is empty. A drawer holding a web page refuses until that page closes.
- Run builds, tests and watchers in a named pane, for example `zen pane run --name tests -- swift test`. Use `zen pane read --pane tests --lines 40` to read output. Use `zen wait tests` for completion or `zen pane run --name dev --wait --output "ready" -- npm run dev` for a readiness line. Read an existing pane before starting another copy.
- Start an Antigravity helper with `zen pane run --name review --task "Review the patch. Report findings without editing." -- zen agy`. Give it a scope and a result to report. `zen wait review` reports a stop, exit or message. Read the result before closing your helper pane.
- Use `--task-file <path>` in place of `--task` to give a helper its first message from a local UTF-8 file.
- Send a message with `zen pane send --pane <pane> --enter "Message"`. A response of `{"queued":true}` means ZenTerm will deliver it once the recipient's input clears.
- Send a file with `zen pane send --pane <pane> --enter - < message.md`. You can omit `-` when standard input is redirected. Bracketed paste preserves line breaks in one block.
- If you are a helper, report completion or a task question to your parent with `zen pane send --pane <parent> --enter "Message"`, then end your turn. Use `ask_question` for the user when you have no parent.
- Interrupt or close only panes you opened. Leave approval and sign-in prompts to the person using the pane.

## Show work

- Pages you open on the same machine share sign-ins with your web floats.
  The person's pages and other agents' pages have separate website sessions.
- Navigate, read, evaluate script, read the console, wait for a URL, snapshot
  or close only pages you opened or pages opened by a descendant in your
  agent session. Other pages return `not_found`.
- When the person has not named a place, treat these as defaults:
  - `--drawer right` when free (fall back to `--split right`, or a new tab if your pane cannot split) for specs, trackers, status boards and long-lived documents: run `zen pane open ./spec.md --drawer right --name spec`. The right drawer is free when `zen list` shows no right drawer in your tab, an idle shell there, or a page of yours. The person hides and shows it with the drawer's shortcut. Pass `--force`, which ends the program the drawer runs, only when the person asked for that.
  - `--float` for short-lived pages blocking your work (logins, OAuth consent, settings, brief single confirmations): run `zen pane open <file-or-url> --float --name login`. A `--float` page is the exception to `--focus`: it shows at once. Wait with `zen wait <page> --url <text> --timeout 600` for a URL, or start `zen wait <page> --timeout 600` before asking for a click to receive `window.zen.send(value)` on a local float. While open, `read`, `eval` and `snapshot` refuse the float, and `snapshot` refuses the other panes of its tab.
  - `--split right` for live previews, design iterations, worked examples and multi-option reviews watched beside the terminal: run `zen pane open <file-or-url> --split right --name preview`. A local file reloads when you write to it; for other URLs use `zen pane navigate preview --reload`.
  - New tab (default, no flag) for full web renders, dense postmortems and long-form plans: run `zen pane open <file-or-url> --name report`. Pass `--focus` only when the person asked to see it.
- Favor themed HTML (`<meta name="zen-theme" content="base">`) for generated user-consumable views (trackers, dashboards, status boards, interactive reviews), and Markdown for local documents that belong in or already exist as Markdown (repo specs, READMEs, docs). In Markdown, draw a flow, a state machine or a sequence as a fenced `mermaid` block; `zen pane console preview` lists a block Mermaid cannot parse.
- Style HTML you write to a file in the theme. Put `<meta name="zen-theme" content="base">` in its `<head>` for themed body text, headings, tables, code and buttons with no stylesheet of your own. For your own styles, read the theme's CSS variables: `--zen-background`, `--zen-ink-normal`, `--zen-ink-subtle`, `--zen-ink-muted`, `--zen-ink-faint`, `--zen-fill-rest`, `--zen-fill-hover`, `--zen-fill-active`, `--zen-border`, `--zen-divider`, `--zen-hairline`, `--zen-accent`, `--zen-on-accent`, `--zen-ansi-0` to `--zen-ansi-15`, `--zen-font-text`, `--zen-font-mono`, `--zen-size-display`, `--zen-size-title`, `--zen-size-body`, `--zen-size-small`, `--zen-space-4` to `--zen-space-32` and `--zen-radius-control`. Never hardcode a color. The variables follow a theme change with no reload. A page on a dev server or a site gets none.
- For a design choice or review with options, show the options side by side on a local HTML page with a button per option that calls `window.zen.send({ choice: 'a' })`, then run `zen wait <page> --timeout 600`. `window.zen.send(value)` is injected on main frames of served files and loopback hosts, returns a Promise, and rejects when `value` is not JSON, exceeds 16 KiB, contains `<zen` or `</zen`, or no free agent parent accepts it. `zen wait <page>` exits 6 with the JSON `value`. Without a `zen wait`, a click delivers `<zen from="...">...</zen>` to your pane while your agent is free.
- `zen pane snapshot preview --out shot.png` saves a PNG of a pane that is showing, header included. A web pane in a tab behind the one showing is drawn from its page alone, without the header, and answers `"capture":"page"`. A terminal there exits 1.
- A web pane you open closes when your pane closes. Pass `--outlive-parent` on `zen pane open` when a page should stay open after your pane closes, such as a tracker, doc or report the user keeps. A drawer page still closes when its tab closes. `--float` does not take `--outlive-parent`.
- Keep ordinary replies in chat. Leave a page you showed open for the person reading it.
