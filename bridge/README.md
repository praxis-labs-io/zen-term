# Bridge

The phone apps connect to this program. It runs on your Mac, lists the agents and programs ZenTerm runs, and passes on what
you answer. It reads a running ZenTerm Server and never starts one. Neither the Mac app nor the Linux app includes it.

**Whoever holds its token can run commands on your Mac.** It can message your agents, and an agent can run anything. The short
list of actions below prevents mistakes. It is not a sandbox.

## Run it

It needs Node.js 22 or newer and a running ZenTerm. There is nothing to install.

```sh
cd bridge
npm start -- --session app      # http://127.0.0.1:4180
npm test
```

| Option | Default | Sets |
| --- | --- | --- |
| `--session` | `dev-app` | whose server to read: `app` is ZenTerm, and `dev-app` is ZenTerm Dev |
| `--socket` | that session's socket | a server at another path |
| `--port` | `4180` | the port on `127.0.0.1` |
| `--tailnet` | off | whether your phone may reach it through Tailscale |
| `--apple-team` | none, and alerts are off | your Apple team's ID, for alerts |
| `--state` | `~/.local/state/zenterm-companion` | where the token, the phones, the pictures and the usage log are kept |

## See a change

`node ../apps/ios/made-up-bridge.mjs` serves made-up agents through this code, so a change shows without touching a real one.
`apps/ios/README.md` says how to open the app on it. To see one route:

```sh
curl -N -H 'Authorization: Bearer x' http://localhost:4184/api/home
```

To try a change on your own agents beside a bridge your phone uses, give it another port and another folder:
`npm start -- --port 4181 --state ~/.local/state/zenterm-bridge-try`.

## On your phone

The phone and this Mac sign in to one tailnet with the same Tailscale login, and HTTPS is on for the tailnet.

```sh
npm start -- --session app --tailnet
tailscale serve 4180            # in another pane. Stop it whenever you stop the bridge
npm run code                    # in a third, shows the code the app scans
```

HTTPS puts this Mac's tailnet name in a public certificate log. Never use `tailscale funnel`, which is public.

**Don't leave `tailscale serve` running without the bridge.** The app keeps asking, and sends its token each time. Another
program on this Mac that takes the port would get it.

## Who gets in

- It listens on `127.0.0.1` alone. Tailscale Serve carries a phone's requests to it.
- Serve says who sent each request, and replaces a login the sender wrote. One that is not this Mac's own login is refused.
- Every request needs an allowed host name and the token, as `Authorization: Bearer <token>`. One from a web page is refused.
- The first start writes a random token to `token` in the state folder, in a file only you can read. To replace it, stop the
  bridge, delete the file, start again, and scan a new code. That also ends alerts on each phone that had the old one.
- It does not start when another user owns or can open the state folder, the token, the push key or the list of phones.

## Alerts

A phone gets an alert when an agent needs you, fails, crashes or finishes. One that finishes where you can see it on the Mac
sends none, unless a phone had a say in that turn. A Mac that sleeps sends nothing.

They need a push key from your Apple developer account. One key serves every app on the team.

1. At developer.apple.com, open Certificates, Identifiers & Profiles, then Keys. Add a key with Apple Push Notifications
   service on, for the sandbox. Apple lets you download the file once.
2. Move `AuthKey_<id>.p8` to the state folder, and keep its name. `chmod 600` it.
3. Start the bridge with `--apple-team <id>` too. The app then offers alerts.

**Apple can read an alert.** It holds the agent's name, its state and workspace, and what it asks, why it failed or the first
words of its last message. A keyed hash stands for the terminal, and a title that holds `user@machine`, a path or a command
gives way to the program's name. What an agent says can still name a machine.

A crash is an agent that exits with an error in a pane that ran it as its command. The server cannot tell one started by hand
in a shell from a normal exit, so that sends no alert.

To end alerts on each phone until its app opens again, stop the bridge, delete `phones.json` from the state folder and start
again. "Scan a New Code" in the app does not end them.

## The usage log

`usage.ndjson` in the state folder keeps when the app was opened, from the phone or the Mac, which action was used, how it
ended and how long it took. For an alert it keeps what Apple answered. It holds no names and no text.

## The files

- `start.mjs` reads the options and wires the parts. `bridge.mjs` has the routes, `access.mjs` decides who gets in, and
  `tailnet.mjs` reads this Mac's tailnet name and login.
- The list: `server-feed.mjs` follows the server, `server-records.mjs` leaves out what a machine
  describes wrongly, `model.mjs` turns the rest into rows, and `home.mjs` lays them out.
  `row-text.mjs` picks a row's words, `row-actions.mjs` what it takes, `program-icons.mjs` its icon, and `latest.mjs` what an
  agent last did.
- An answer: `actions.mjs` checks it against the terminal as it is now, then sends it.
- A screen: `screen.mjs` reads it, `screen-text.mjs` fits it to a phone, and `prompt.mjs` finds a Claude Code prompt and its
  choices. `painted.mjs` and `grid.mjs` draw a full-screen program, and `fitting.mjs` lends its terminal the phone's size.
- A conversation: `transcript.mjs` finds the file Claude Code writes and reads its end, through `remote-transcript.mjs` on
  another machine. `conversation.mjs` picks what to show, `markdown.mjs` splits it into blocks, and `queue.mjs` reads what
  waits for the agent.
- Pictures: `pictures.mjs` keeps those a phone sends as files, and a message carries their paths.
- Alerts: in `push/`, `alerts.mjs` decides which, `tell.mjs` words them, `apple-app.mjs` gives them to Apple, and `phones.mjs`
  keeps the phones that allowed them.

## What to know before you change it

- **The bridge decides and words everything, and an app only draws.** A rule in an app would need a copy in the next one.
- **Some rules are copies of the Mac app's:** which program is an agent, its icon, what counts as waiting, and the colors a
  theme gives. They belong in `zenterm-core`. A test holds the icons to `ProcessIcon.swift`, and nothing holds the others.
- **Read a screen with `lines: 0`.** With more, the server scrolls the real pane of an idle full-screen agent to read it.
- **An answer carries a mark of the screen it was read from,** and a screen that changed refuses it. The prompt can still
  change between that check and the key, which is one round trip to the server.
- **`terminal.keys` waits** until nobody has typed in that terminal for 3 seconds, and cannot be called off. So the bridge
  refuses a key in the 4 seconds after one.
- **Codex reports no state.** It shows as No Status and raises no alert.
- **Claude Code does not document the files and screens this reads.** When they change, an agent opens on its terminal.
- **Reading an agent that is done clears its unseen label,** because a person has its screen open.

## Routes

| Route | Answers |
| --- | --- |
| `GET /theme.json` | ZenTerm's theme: its colors by name, and whether it is dark. The list's `theme` changes when it does |
| `GET /api/home` | the list as one line of JSON, another line at each change, and an empty line every 15 seconds. It holds each row once, and for all machines and each one its sections by priority and by workspace |
| `POST /api/read` | one terminal: see below |
| `POST /api/act` | does one of the actions below, or says in `kind` and `message` why not |
| `POST /api/pictures` | keeps the JPEG in the body, up to 8 MB, for 30 days, and gives the `name` to send with a message |
| `POST /api/picture` | `{"terminal", "id", "index"}` gives one picture of a message in the conversation, by the message's `id` |
| `GET /api/alerts` | whether the `app` can get alerts |
| `POST /api/alerts` | `{"device"}` keeps a phone, by the name Apple gave it |

`/api/read` takes the `terminal`, and two more:

- `seen` asks for the agent's `conversation`. Send its last `version`, or an empty string, and the items come only when they
  changed.
- `fit`, as `{"columns": 80, "rows": 58}`, has a full-screen program draw for that size. Send it with every read: the size goes
  back after 6 seconds, at a read without it, or when someone types at the Mac.

It answers:

| Field | Holds |
| --- | --- |
| `mark` | what an answer to this screen carries. It stands for the whole screen, except a dot that blinks and a time that ticks |
| `lines` | the screen, fitted to a phone |
| `grid` | a full-screen program's screen with its colors, in place of `lines`. `isFitted` says whether it draws for `fit` |
| `prompt` | the Claude Code prompt on the screen and its choices, or null |
| `suggestion` | the prompt Claude Code suggests, or null |
| `typed` | a draft left in Claude Code's message box, once it has been still for a moment, or null |
| `conversation` | its `version`, `items` and `context`, which is how much of its context the agent has filled, or null |
| `needsTerminal` | whether the screen asks for something the messages leave out |

| Action | Does | Refuses |
| --- | --- | --- |
| `{"action": "key", "terminal", "key", "mark"}` | presses one key in an agent that is blocked, or that never reports its state | a screen that no longer has that mark, and a terminal someone is typing in. Over a half-written message in Claude Code, any key but Escape |
| `{"action": "message", "terminal", "text", "mark"}` | sends a message to an agent that is not blocked. `queued` means it waits for a draft at the Mac. `"pictures"` is a list of names | a blocked agent. With no reported state, a screen that no longer has that mark. Pictures for an agent on another machine |
| `{"action": "reply", "terminal", "text", "mark"}` | answers a blocked Claude Code agent with text: presses Escape, which turns the prompt down, then sends the message | any other agent, a screen that no longer has that mark, a terminal someone is typing in, and an input box with other text in it |
| `{"action": "take_back", "terminal", "id"}` | takes a queued message back from Claude Code and gives its `text`, or says that the agent has it. The others are queued again, in order. When the Mac cannot tell which came back, or cannot empty the input box, `text` holds every queued message it knows of and `said` says so | a blocked agent, a terminal someone is typing in, an input box with text in it, and a queue with a picture in it, which would be lost |
| `{"action": "send_typed", "terminal", "typed"}` | presses Enter on the draft left in Claude Code's message box. `typed` is the draft as `/api/read` gave it | a blocked agent, a terminal someone is typing in, and a draft that changed |
| `{"action": "clear_typed", "terminal", "typed"}` | takes that draft out of the message box | the same |
| `{"action": "stop", "terminal", "mark"}` | presses the program's stop key, and says what happened in `outcome` | a blocked agent whose screen no longer has that mark, because the key answers its prompt |
| `{"action": "end", "terminal"}` | ends the program | |

Keys, messages and replies go only to agents, and never into a password prompt.

A reply waits up to 4 seconds after Escape for an empty input box, so its text joins nothing that is there. The `kind` of a
failed one says what became of the prompt:

| `kind` | The prompt | The message |
| --- | --- | --- |
| `turned_down` | is gone | was not sent, or got no answer and may have arrived. `message` says which |
| `still_waiting` | got Escape, and the agent still waits | was not sent |
| anything else | is as it was, unless Escape itself got no answer | was not sent |
