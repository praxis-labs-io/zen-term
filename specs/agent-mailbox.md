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
| `text` | UTF-8, 64 KiB at most |
| `data` | optional JSON, 64 KiB at most; a `page` message's value goes here |
| `sent_at` | the server's clock |

A mailbox has two parts. **Waiting** holds 200 undelivered messages, and a send past that is `refused` and names the
receiver. **History** holds the last 200 delivered messages, each with `delivered_at` and `delivered_by` (`take`,
`wait` or `typed`), and drops the oldest past that. A message moves from waiting to history when the adapter takes
it, or when a wait answers with it, so the receiver hears each once. History is for the person's view: no verb
delivers from it. A message the server typed as an envelope goes straight to history, so the view covers a typed
receiver too. Both parts are in memory and gone with the terminal.

## Protocol (zen-server)

- `mailbox.attach {terminal, wake}`: `wake` is `self` or `nudge`. Answers the count waiting. The server binds the
  attachment to the terminal's foreground process and drops it when that process exits.
- `mailbox.send {to, kind, text, data, in_reply_to}` with the caller. Answers `{id, delivery}`, `delivery` being
  `mailbox` or `typed`. Into a terminal with no attachment the server types today's envelope under today's rules,
  refusals included.
- `mailbox.take {terminal, max}`: answers the oldest waiting messages and moves them to history. Only the
  terminal's own caller may take.
- `mailbox.list {terminal}`: answers `{waiting, history}`, oldest first, and moves nothing. It is for the app's
  view, and `zen inbox --peek` reads its `waiting`.
- `terminal.send` with `enter: true` into an attached terminal is stored as a `text` message, so `zen pane send`
  keeps working. Without `enter` it types, as a person's paste does.
- The server's helper notes become `note` messages, with the facts as `data`: `event` (`stopped`, `blocked`,
  `working`, `exited`), `exit_code`, `ended_by_user`.
- `terminal.wait` answers `reason: "message"` with the whole `message`, and takes it from the mailbox.
  `any_message` stays for a typed receiver.
- A message to a terminal on another machine goes to that machine's server, as `terminal.send` does. A wait still
  hears only messages that arrive at its own server.

## CLI

- `zen ask <pane> "<text>"` sends a `question` and holds until its `answer`, printing the message as JSON. Takes
  `--timeout` and `--pretty` as `zen wait` does.
- `zen answer <id> "<text>"` sends an `answer`.
- `zen report "<text>"` sends a `report` to the caller's parent. `--data <json>` and `--file <path>` attach a
  structured result. Outside a pane with a parent it is a `bad_request`.
- `zen inbox` takes and prints the caller's waiting messages. `--peek` leaves them.
- `zen pane run --task` sends the first task as a `task` message once the helper's mailbox attaches, and types it
  when the helper attaches none.
- `zen context` tells an attached agent about `ask`, `answer` and `report` in place of the envelope's reply command.

## Adapters

- **Pi:** the extension attaches with `wake: self`, takes on the server's event and delivers each message as a custom
  message. This replaces the watch work in `specs/pi-native.md` ticket 6 where the two overlap.
- **Claude:** the session hook attaches. Which hook drains mid-turn, and whether one can start a turn, is unproven,
  so ticket 4 proves it first. The fallback is `wake: nudge` with a drain on the next prompt.
- **agy:** the same question as Claude, in ticket 5.
- **Any other program:** no attachment, typed envelopes.

## Open

- Whether a Claude or agy hook's injected context reads as more trusted than a paste, and what label counters that.
- Whether a mailbox outlives a server restart. This spec says no.
- Where the chrome shows messages: the Agents list, the pane, or both. The design goes on the canvas before ticket 6.

## Tickets

1. **zen-server: the mailbox.** The message model, `mailbox.attach`, `send`, `take`, `list`, the cap, the sender and
   reply checks, the fall back to a typed envelope, and the attachment ending with its process.
   Done when: a send to an attached terminal is stored and typed nowhere; a send to an unattached one types today's
   envelope; `from` is the caller whatever the text says; a `task` from a non-parent and an `answer` to a message
   the sender never received are refused; the attachment drops when the agent exits; send 201 is refused; a taken message and a typed one both show in
   `mailbox.list`'s `history` with how they were delivered, and delivery 201 drops the oldest.
2. **zen-server: notes, waits and the nudge.** Helper notes as `note` messages, `terminal.wait` answering with the
   message and taking it, `terminal.send` with `enter` stored as `text`, the `nudge` wake queued behind a draft, and
   delivery held while the receiver is blocked on the user.
   Done when: a parent holding a wait hears a helper's report once, in the wait and not in its mailbox; a note
   carries `ended_by_user`; a message to a blocked agent arrives after the block clears; the nudge holds no sender
   text.
3. **zen-term: pin, ServerKit, CLI and docs.** Move `vendor/zen-server` to tickets 1 and 2. `ServerConnection` gains
   the four verbs. `zen ask`, `answer`, `report` and `inbox`. Update `docs/control-protocol.md`, the shared SKILL.md
   and the helpers guide, and `zen context`.
   Done when: ServerKit tests against the built server round-trip each verb; `zen report` from a helper ends its
   parent's `zen wait` with the report as JSON; `zen ask` prints the answer and exits 5 on a timeout.
4. **zen-term: the Claude adapter.** First, prove on a dev build which Claude Code hooks can drain mid-turn and
   whether any can start a turn, and record the result here. Then attach from the session hook and drain.
   Done when: a helper's report reaches a Claude parent with no text typed into its prompt while the person holds a
   draft there, and the draft is untouched.
5. **zen-term: the Pi and agy adapters.** Pi attaches with `wake: self`. agy follows ticket 4's finding.
   Done when: Pi receives a message mid-command without `any_message`; an idle Pi starts one turn per message.
6. **zen-term: messages in the chrome.** The view the canvas design settles, fed by `mailbox.list`.
   Done when: a person can read, for any agent, each message it was sent, its kind and its sender.
7. **zen-term: retire the envelope for attached agents.** Remove the reply-command guidance and the screen-read
   result steps from the guides for attached agents. The envelope and its rules stay for typed receivers.
   Done when: the helpers guide collects a result with `zen wait` alone.

Order: 1, 2, 3, then 4 and 5 in either order. 6 lands with the first of 4 and 5. 7 last.
