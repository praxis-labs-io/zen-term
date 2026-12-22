# Agent mailbox

Agents exchange typed messages through a mailbox ZenTerm Server holds for each terminal. Today every message between
agents, every helper note and every page message is an envelope typed into the receiver's prompt, the input a person
also types in.

## Problem

Typing does two jobs at once: it carries the content and it starts the receiver's turn. That keeps any program with a
prompt reachable and keeps every message in the person's view. It also costs this:

- **The prompt is shared with the person.** Sends queue behind a draft, Claude needs `set_aside`, and
  `zen pane read` cannot tell a pasted message from typed text.
- **The sender is a string.** Text containing `<zen` is refused, and the guides say an envelope proves nothing.
- **Nothing links a reply to its question.** A task, a question, an answer and a status note look alike, and the
  receiver sorts them by reading prose.
- **A result is read off the screen.** `zen pane read --since-task` returns terminal rows, not the helper's answer.
- **Delivery depends on the receiver's state.** A send is refused into a blocked agent and held behind a busy one,
  and Pi reads one only between commands, hence `any_message`.
- **The rules live in prose.** `--enter` or it never submits, hear each stop once, wait again after a block.

## Decisions

- **The server owns the mailbox.** One per terminal, in memory, gone with the terminal. The server sets the sender
  from the caller it verified, so a message's `from` is a fact, not text.
- **Typing stays.** A person types into a prompt as today. A terminal with no mailbox attached receives every
  message as today's typed envelope, so an agent with no setup, and a program that is no agent, still work.
- **An agent's setup attaches the mailbox.** Its session hook or extension tells the server it will drain, and how
  it wakes. The attachment ends when that agent's process exits, and the terminal falls back to typed envelopes.
- **Content never enters the prompt of an attached terminal.** Its adapter drains the mailbox and hands each message
  to the agent labelled as another pane's, never as the user's.
- **Waking is separate from delivery.** An adapter that can start a turn itself wakes on the server's event. For one
  that cannot, the server types a fixed nudge that holds a count and no sender text, queued behind a draft as a send
  is today.
- **Messages have a kind.** `task`, `question`, `answer`, `report` and `text` from an agent, `note` from the server
  and `page` from a page. `answer` and `report` name the message they reply to.
- **A report is the result.** A helper hands its parent the result as a message, and the parent's wait returns it.
  Reading the screen is for watching a helper, not for collecting its answer.
- **Storing a message answers nothing.** A message to an agent blocked on the user is stored and delivered once it
  is free. `terminal.keys`, and a typed send, into that agent stay refused as today.
- **Authority does not change.** Only a parent and the user set a task. A `question` goes to the sender's parent. No
  message kind answers a permission or login prompt. The server refuses a `task` from a terminal that is not the
  receiver's parent, and an `answer` or `report` whose `in_reply_to` the sender never received.
- **The person sees every message.** The chrome shows what each agent was sent and by whom. This replaces the XML
  in the transcript and ships with the first adapter, not after it.

## Model

A message:

| Field | Holds |
| --- | --- |
| `id` | the server's id, unique on that server |
| `kind` | `task`, `question`, `answer`, `report`, `text`, `note` or `page` |
| `from` | the sender's terminal address, set by the server; absent on a `note` about no terminal |
| `from_name` | the sender's pane name, when it has one |
| `in_reply_to` | the `id` this answers; required on `answer`, optional on `report` |
| `text` | UTF-8 |
| `data` | optional JSON; a `page` message's value goes here |
| `sent_at` | the server's clock |
| `redelivered` | true on a message handed out again after a take that was never acknowledged |

`text` and `data` together are 64 KiB at most.

A mailbox has two parts. **Waiting** holds undelivered messages, 200 or 1 MiB at most, whichever comes first, and a
send past either is `refused` and names the receiver. **History** holds the last delivered messages under the same
two limits, each with `delivered_at` and `delivered_by` (`take`, `wait`, `typed` or `dropped`), and drops the oldest
past either. History is for the person's view: no verb delivers from it. A message the server typed as an envelope
goes straight to history, so the view covers a typed receiver too. Both parts are in memory and gone with the
terminal.

**A take is a lease.** A taken message stays in waiting, hidden from the next take, until the adapter acknowledges
it, which moves it to history. One not acknowledged within 30 seconds, on a monotonic clock, is handed out again
with `redelivered: true`. A wait that answers with a message acknowledges it once the answer is written to the
caller's connection. So a message is lost by no crash between the take and the agent's context, and an adapter
acknowledges only after the agent has it. A receiver can see one twice and tells by `id`.

**A blocked receiver holds its mail.** While the receiver is blocked on the user, a take answers nothing and the
server sends no nudge. The sender is told so, in `delivery`.

**A dropped attachment drops its mail.** When the attachment ends, each waiting message, leased ones included, moves
to history as `dropped`, and the server sends each sender that is an agent a `note` naming the message's `id` and
saying the receiver's agent exited. A later agent in that terminal starts with an empty mailbox, so it never takes
up a task set for the one before it. A `zen ask` waiting on that message ends with the note.

## Protocol (zen-server)

- `mailbox.attach {terminal, wake}`: `wake` is `self` or `nudge`. Answers the count waiting. The server binds the
  attachment to the terminal's foreground process and drops it when that process exits.
- `mailbox.send {to, kind, text, data, in_reply_to}` with the caller. Answers `{id, delivery}`. `delivery` is
  `mailbox`, `typed`, or `held` with `blocked_on` (`permission`, `question` or `auth`) when the receiver is blocked
  on the user. Into a terminal with no attachment the server types today's envelope under today's rules, refusals
  included.
- `mailbox.take {terminal, max}`: answers the oldest waiting messages that hold no lease, and leases them. Only the
  terminal's own caller may take.
- `mailbox.ack {terminal, ids}`: moves those leased messages to history. An `id` that holds no lease is ignored.
- `mailbox.list {terminal}`: answers `{waiting, history}`, oldest first, and moves nothing. It is for the app's
  view, and `zen inbox --peek` reads its `waiting`.
- A `mailbox` event `{terminal, waiting, change}` goes out on the server's event stream whenever either part
  changes, `change` being `arrived`, `delivered`, `dropped` or `released` (a block cleared, or a lease ran out). It
  holds counts and no message text. The app and a `wake: self` adapter act on it, and neither polls.
- `terminal.send` with `enter: true` into an attached terminal is stored as a `text` message, so `zen pane send`
  keeps working. Without `enter` it types, as a person's paste does.
- The server's helper notes become `note` messages, with the facts as `data`: `event` (`stopped`, `blocked`,
  `working`, `exited`), `exit_code`, `ended_by_user`.
- `terminal.wait` answers `reason: "message"` with the whole `message`, and acknowledges it.
  `any_message` stays for a typed receiver.
- A message to a terminal on another machine goes to that machine's server, as `terminal.send` does. A wait still
  hears only messages that arrive at its own server.

## CLI

- `zen ask <pane> "<text>"` sends a `question` and holds until its `answer`, printing the message as JSON. Takes
  `--timeout` and `--pretty` as `zen wait` does.
- `zen answer <id> "<text>"` sends an `answer`.
- `zen report "<text>"` sends a `report` to the caller's parent. `--data <json>` and `--file <path>` attach a
  structured result. Outside a pane with a parent it is a `bad_request`.
- `zen inbox` takes and prints the caller's waiting messages, and acknowledges them once they are written to
  standard output. `--peek` leaves them. `--no-ack` leaves the acknowledgement to a later `zen inbox --ack <id>...`,
  for an adapter that hands the messages on itself.
- `zen ask`, `zen answer`, `zen report` and `zen pane send` print `held` and what the receiver is blocked on when
  the server answers so, as `zen pane send` prints `{"queued":true}` today.
- `zen pane run --task` sends the first task as a `task` message once the helper's mailbox attaches, and types it
  when the helper attaches none.
- `zen context` tells an attached agent about `ask`, `answer` and `report` in place of the envelope's reply command.

## Adapters

- **Pi:** the extension attaches with `wake: self`, takes on the `mailbox` event, delivers each message as a custom
  message and acknowledges it once Pi has it. This replaces the watch work in `specs/pi-native.md` ticket 6 where
  the two overlap.
- **Claude:** the session hook attaches with `wake: nudge`, and three hooks drain, as Claude hooks, below, found:
  `PostToolUse` during a turn, `Stop` at the end of one, and `UserPromptSubmit` when the nudge or the person
  submits. The nudge is needed only for a Claude that sits idle at its prompt.
- **agy:** the same question as Claude, in ticket 5.
- **Any other program:** no attachment, typed envelopes.

## Claude hooks

Proven on Claude Code 2.1.354 on Linux, headless (`claude -p`), one run each, with a file standing in for the
mailbox and a hook that printed its contents:

| Hook | Result |
| --- | --- |
| `PostToolUse`, `additionalContext` | Mail written during a turn reached Claude with the next tool result, in that turn. |
| `UserPromptSubmit`, `additionalContext` | Mail waiting reached Claude with the prompt. |
| `Stop`, `decision: "block"` with the mail as `reason` | Claude took another turn with the mail. With no mail it stopped. |

- **The label decides what Claude does with a message.** A `task` labelled as from another pane and not the user
  was reported and not acted on, through `PostToolUse` and through `Stop`. The same `task` labelled as from the
  parent that set its task was acted on. So the adapter writes the label from the server's `from` and the
  terminal's parent, never from the message.
- **A `Stop` drain can loop.** Each blocked stop starts a turn, and mail that keeps arriving keeps blocking. The
  second stop carries `stop_hook_active`. The adapter drains at most once per run of blocked stops, then lets Claude
  stop and leaves the rest for the nudge.
- **Every `PostToolUse` runs the hook**, mail or none. The hook checks for mail without starting `zen` when there
  is none.

Not proven: an interactive session, a Claude idle at its prompt, the nudge beside a person's draft, and a tool call
a subagent makes. Those need a dev build on a Mac.

## Open

- Whether an agy hook can do what Claude's do. Ticket 5 proves it.
- How the Claude hook checks for mail without a process and a socket round trip on every tool call.
- Whether a mailbox outlives a server restart. This spec says no.
- Where the chrome shows messages: the Agents list, the pane, or both. The design goes on the canvas before ticket 6.

## Tickets

1. **zen-server: the mailbox.** The message model, `mailbox.attach`, `send`, `take`, `ack`, `list`, the `mailbox`
   event, both caps, the lease, the sender and reply checks, the fall back to a typed envelope, and the attachment
   ending with its process and dropping its mail. Tests use an injected clock.
   Done when: a send to an attached terminal is stored and typed nowhere; a send to an unattached one types today's
   envelope; `from` is the caller whatever the text says; a `task` from a non-parent and an `answer` to a message
   the sender never received are refused; the attachment drops when the agent exits; send 201, and a send past
   1 MiB, are refused; an acknowledged message
   and a typed one both show in `mailbox.list`'s `history` with how they were delivered, and history drops its
   oldest past either limit; a take never acknowledged is handed out again after 30 seconds with `redelivered`, and
   an acknowledged one never is; when the agent exits with mail waiting, each message is `dropped` and its sender
   gets one note naming it; every change sends one `mailbox` event with no message text.
2. **zen-server: notes, waits and the nudge.** Helper notes as `note` messages, `terminal.wait` answering with the
   message and acknowledging it, `terminal.send` with `enter` stored as `text`, the `nudge` wake queued behind a
   draft, and delivery held while the receiver is blocked on the user.
   Done when: a parent holding a wait hears a helper's report once, in the wait and not in its mailbox; a wait whose
   connection drops before the answer leaves the message waiting; a note carries `ended_by_user`; a send to a
   blocked agent answers `held` with what it is blocked on, a take there answers nothing, and the message arrives
   after the block clears; the nudge holds no sender text.
3. **zen-term: pin, ServerKit, CLI and docs.** Move `vendor/zen-server` to tickets 1 and 2. `ServerConnection` gains
   the five verbs. `zen ask`, `answer`, `report` and `inbox`. Update `docs/control-protocol.md`, the shared SKILL.md
   and the helpers guide, and `zen context`.
   Done when: ServerKit tests against the built server round-trip each verb; `zen report` from a helper ends its
   parent's `zen wait` with the report as JSON; `zen ask` prints the answer and exits 5 on a timeout, and ends with
   the note when the receiver's agent exits; `zen inbox --no-ack` leaves its messages leased.
4. **zen-term: the Claude adapter.** Attach from the session hook and drain from the three hooks Claude hooks names,
   with the label from the server's facts, the one drain per run of blocked stops, and the check that costs nothing
   with no mail. First, prove on a dev build the cases that section lists as not proven.
   Done when: a helper's report reaches a Claude parent with no text typed into its prompt while the person holds a
   draft there, and the draft is untouched; the adapter acknowledges only after Claude has the message; a `task` from
   a pane that is not the parent is not acted on; mail that keeps arriving does not hold Claude in one turn.
5. **zen-term: the Pi and agy adapters.** Pi attaches with `wake: self`. agy follows ticket 4's finding.
   Done when: Pi receives a message mid-command without `any_message`; an idle Pi starts one turn per message.
6. **zen-term: messages in the chrome.** The view the canvas design settles, fed by `mailbox.list` and refreshed on the
   `mailbox` event, never on a timer.
   Done when: a person can read, for any agent, each message it was sent, its kind and its sender.
7. **zen-term: retire the envelope for attached agents.** Remove the reply-command guidance and the screen-read
   result steps from the guides for attached agents. The envelope and its rules stay for typed receivers.
   Done when: the helpers guide collects a result with `zen wait` alone.

Order: 1, 2, 3, then 4 and 5 in either order. 6 lands with the first of 4 and 5. 7 last.
