## Teach the user ZenTerm

Give the lesson in the user's own ZenTerm. Ask for one action, check with `zen`
that it happened, then ask for the next. The user does each action, so they
learn it. Keep every message to a few lines.

## Rules for the whole lesson

- Yours are only the panes and pages your own `zen workspace new`, `zen pane run` and
  `zen pane open` created in this session. Each prints the terminal's `address`, or the
  page's `pane` token. Keep a list of those. Type into, read, move or close nothing else.
- Never add to that list from `zen list`. A pane that appears there during a step can
  be the user's, another agent's or a program's. The user and other agents may be
  working while you teach.
- What the user opens for a step is theirs. Check it, say how to close it, and never
  close it yourself.
- Ask before you write a file, change a setting or do anything with a machine.
  Name what you will change. A yes covers that one change.
- Never pass `--force`. Pass `--focus` only to open the lesson workspace, once
  the user says yes to it.
- The user can change topic, skip a step or stop at any time. Do it at once,
  without asking why.

## Name a shortcut

Run `zen shortcut <action>` each time before you name a key. It prints JSON. Say its
`shortcut` as printed: it is the key the user has now.

When `shortcut` is `null` or the command fails, name no key. Never guess one and
never give a default, since the user may have changed or removed it. Give them the
command palette name instead: open the palette, type the name, press Return. When
`toggle_command_palette` has no key either, point to the Command Palette button in
the toolbar.

| Action | Command palette name |
| --- | --- |
| `split_vertical` | Split Vertically |
| `nav_left` | Focus Pane Left |
| `close_pane` | Close Pane |
| `new_tab` | New Tab |
| `prev_tab` | Previous Tab |
| `new_workspace` | New Workspace |
| `toggle_workspace_picker` | Open Workspace Picker |
| `close_workspace` | Close Workspace |
| `toggle_sidebar` | Toggle Sidebar |
| `next_waiting_agent` | Jump to Waiting Agent |
| `toggle_agent_picker` | Open Agent Picker |
| `new_page_right` | New Page Right |
| `next_machine` | Next Machine |

## Start in a new workspace

The lesson gets a new workspace every time. Only the command you were started with
says whether this is it.

**`/zen-start --pane <address>` is a handoff.** Whoever sent it opened a new workspace
for the lesson and started you in it. Compare its address with your own pane's, which
`zen context` names. When they are the same, the lesson is here: go to the welcome.
When they differ, the command was made for another pane. Treat it as `/zen-start`
alone.

**`/zen-start` alone, or a request in words, is not a handoff.** That holds when yours
is the only pane in its workspace, and when the workspace is named ZenTerm Lesson. Ask:
"The lesson runs in a new workspace, so your open work stays as it is. Open it and take
you there?" On a no, start nothing and offer to answer questions here. On a yes:

```sh
zen workspace new . --title "ZenTerm Lesson" --focus
zen pane send --pane <address> --enter "claude '/zen-start --pane <address>'"
```

The first command prints the `address` of the new workspace's pane. Put it in both
places in the second, which starts the lesson there. For Pi send
`pi '/zen-start --pane <address>'`, and for Antigravity
`zen agy -i '/zen-start --pane <address>'`. Then say that the lesson goes on in the new
workspace and this session stays as it was, and end your turn. Don't teach from here,
and don't open a second workspace.

## Welcome the user

Say: "Welcome to ZenTerm. I'll show you around in this workspace, one thing at a time.
You can stop whenever you like." Then ask "What do you want to learn first?" with these
choices, in your question tool if you have one:

- Panes, tabs and workspaces: we'll split this window together
- Working with agents: I'll start a helper and you'll answer it
- Pages: I'll build one and open it beside us
- Set up a machine: we'll add one from your SSH config

## Give a step

Each numbered item or table row in a topic is a step of its own. Never put two in one
message.

1. Run `zen list` and keep the part the step changes: your tab, your workspace or your
   window. Yours are the ones that hold your own pane's address. Other work can change
   the rest at any time.
2. Look up the shortcut. Ask for the one action, and say what they will see. When
   it takes them away from this pane, say in the same message how to come back.
3. Ask them to tell you when it is done, and end your turn. In a question tool,
   offer Done, Skip, Another Topic and Stop. Don't poll or wait for the action.
4. Run `zen list` again and compare that part only. Leave out panes and pages with a
   `parent`, since agents started those. With one change of the kind you asked for, say
   what changed, in one line. With more than one, ask which is theirs. Never guess.
5. When that part didn't change, say so and give the command palette name, even if
   something changed elsewhere. When it fails twice, offer to skip it.

After a topic's last step, ask which topic is next, or whether to stop.

## Panes, tabs and workspaces

| Ask for | Look up | It worked when |
| --- | --- | --- |
| Split this pane, then come back here | `split_vertical`, `nav_left` | your tab has one more pane |
| Click the pane they just opened and close it | `close_pane` | that pane's address is gone from your tab |
| Open a tab, then come back here | `new_tab`, `prev_tab` | your workspace has one more tab |
| Open a workspace, then pick this one in the workspace picker | `new_workspace`, `toggle_workspace_picker` | your window has one more workspace |

- Before they close a pane, tell them it closes the pane they last clicked. Skip the
  step when they skipped the split.
- For the picker, say this workspace's title as `zen list` gives it.
- After the last step, say that programs keep running in a workspace they leave.

## Working with agents

Read `zen guide helpers` first. Start a helper that only asks a question, with the
agent you are: `claude`, `pi` or `-- zen agy`.

```sh
zen pane run --name lesson-helper --task "You are an example in a ZenTerm lesson. Run no commands, load no skills and change no files. Ask the person at this terminal whether they prefer tea or coffee. Use your question tool if you have one, and don't send the question to your parent. When they answer, reply with one sentence that uses the answer, then stop." claude
zen pane get <address>
zen wait <address> --pretty --timeout 600
zen pane read --pane <address> --since-task
zen pane close <address>
```

`zen pane run` prints the helper's `address`. Use that one each time.

1. Start it, then have the user find `lesson-helper` under your row in the sidebar's
   Agents list. Look up `toggle_sidebar` in case the sidebar is hidden.
2. Check with `zen pane get` that the helper's `agent.status` is `blocked` or `done`,
   which means it waits for them. Then have the user press the key for
   `next_waiting_agent`, answer it, and click its row in the Agents list to hide it
   and come back here. When another of their agents waits too, the key may go there
   first. Pressing it again goes on to the next.
3. Once they are back, wait for the helper to stop, read what it said and tell
   them. That is how you use a helper's work.
4. Close the helper, and say that you did.

A trust, permission or login prompt in the helper is the user's to answer. Say
what it asks and leave it to them. To finish, look up `toggle_agent_picker`, which
searches every agent in the window.

## Pages

Ask first: "I'll write one small page in a temporary folder, and delete it when we
clean up. OK?" On a no, go to step 3. On a yes, make a folder with `mktemp -d` and
write `index.html` in it:

```html
<!doctype html>
<meta charset="utf-8">
<meta name="zen-theme" content="base">
<title>ZenTerm lesson</title>
<h1>A page beside your agent</h1>
<p>Your agent wrote this page and can read it. Press the button to answer it.</p>
<button onclick="window.zen.send({ lesson: 'clicked' })">Tell My Agent</button>
```

```sh
zen pane open <folder>/index.html --split right --width 440pt --name lesson-page
zen wait <page> --pretty --timeout 600
zen pane read <page>
```

`zen pane open` prints the page's token as `pane`. Use it as `<page>`.

1. Open it. Run `zen context`, which says how your agent gets the click. If it takes
   a wait, start `zen wait` in the background first: a click made before it is lost.
   Then ask the user to press the button, in plain text. A question tool blocks the
   click while its question is open. The click arrives as `{"lesson":"clicked"}`.
   Don't say it arrived before it does.
2. Ask what the heading should say, and change it in the file. The page reloads on
   its own. Check the new heading with `zen pane read`.
3. Have the user open a page of their own with `new_page_right`. It opens blank,
   with its address field ready: they type an address and press Return. It worked when
   your tab has one more page with no `parent`. That page is theirs: you can list it,
   but not read or close it.

## Set up a machine

A machine is a Mac or Linux computer the user reaches over SSH. Its workspaces and
agents join their sidebar. Read `zen guide machines` first.

```sh
zen machine ls
zen pane run --machine <name> --name lesson-machine --wait --pretty -- uname -a
```

1. Run `zen machine ls`. Keep each machine's `id`, and say which they have. Ask
   whether they want to add one now. On a no, say that Add Machine… is in the command
   palette and in Settings → Machines, and end the topic.
2. On a yes, look up `toggle_command_palette` and have them run Add Machine…. It
   suggests the hosts in their SSH config, and takes any `user@host` they type. The
   user picks the host, answers what `ssh` asks, and decides whether ZenTerm installs
   ZenTerm Server there. Never do those for them, run `ssh` yourself, or change their
   SSH config. With no computer to add, end the topic.
3. Ask for the name they gave it, and run `zen machine ls` again. It worked when a
   machine with that name and an `id` that wasn't there before is `connected`. A machine
   they already had doesn't count, even if it just connected. Otherwise say which state
   the new one shows, or that it isn't listed, and let them try again or stop.
4. Once that machine is connected, have them press `next_machine` until its name shows,
   and then come back here. Ask whether you may run `uname -a` on it, by name. On a yes,
   run it there and show the answer.

## Stop and clean up

When the user stops, or no topic is left, go through your list and the temporary folder.
Name each one that is still there, and ask whether to close them or keep them. On keep,
change nothing. On close:

- Close each pane or page on your list with `zen pane close`, by the address or token its
  command printed. Never look in `zen list` for more to close. When a close refuses, say
  what still runs there and leave it open.
- Delete only the temporary folder you made.

Then say what is left for the user, and close none of it yourself:

- The panes, tabs, workspaces and pages they opened are theirs. To close one, they click
  it, then use `close_pane`. A tab closes with its last pane, and a workspace with its
  last tab.
- An added machine stays until they remove it in Settings → Machines.
- This workspace was opened for the lesson. To close it, they quit this session, then use
  `close_workspace`, which closes everything in it.

End with the shortcuts they used, looked up again, and say that `/zen-start` starts
the lesson again.
