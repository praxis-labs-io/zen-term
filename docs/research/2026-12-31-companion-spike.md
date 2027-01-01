# Companion spike

31 December 2026. What one day of building and using a phone companion for ZenTerm showed.

**Build it.** The spike set out to learn whether a person would reach for ZenTerm on a phone. Its one user did, from the first
hour, and wrote most of the requests in this spike from the app itself.

## The four answers

The bridge logged 2 hours 45 minutes of use on one day. The plan asked for a week, so the first answer may change.

1. **Do you reach for it?** Yes. The phone opened it 24 times, sent 29 messages and answered 11 prompts. Measured.
2. **Can you judge a prompt from a phone?** Yes for permission prompts and questions, once the app drew their choices as
   buttons. Plan approvals were not tried.
3. **Do alerts arrive, and how fast?** The web page's do. 10 measured alerts took 319 to 504 ms. The app's own alerts work in
   the simulator and wait for an Apple push key.
4. **What was missing?** In the order it was asked for: sending text, a native app, messages in place of terminal output,
   motion, pictures, editing a queued message, and word that another agent needs you. All are built.

Sending a message took 202 to 264 ms over 16 sends. Measured.

## What to keep

- **The bridge decides and words everything, and the app only draws.** Each of the later features changed few Swift files.
- **Messages first, with the terminal one tap away.** An agent without a reader opens on its terminal, so no agent is
  unusable.
- **An answer carries a mark of the screen it was read from.** A prompt that changed is refused. 3 of
  14 answers were refused, and whether those prompts had changed is unknown.
- **The 18 iPhone branches.** Each is one reviewable change with its tests, and shows what its ticket has to cover.

## What to build again

- **The bridge.** It is a Node program that runs while a terminal session does. It belongs in ZenTerm, with its rules in
  `zenterm-core`, next to the ones it copies today.
- **Readers.** The Claude Code reader uses files and screens that Claude Code does not document. Each agent needs its own
  reader behind one interface. Codex and Pi save session files too.
- **The web page.** Drop it once the app's alerts work.

## What it needs from zen-server

- Calls on one connection answer in order, so one slow machine held up every other for up to 27 seconds. The bridge opens
  a connection for each machine to avoid it.
- Codex reports no state, so it raises no alert.
- A prompt Claude Code suggests reads as typed text, in `zen pane read` too.
- An agent read on the phone stays Done on the Mac, because nothing marks it as seen.
- An agent's messages on another machine cannot be read from this Mac.

## Not known

- Cellular, an alert through Apple to the app, a prompt answered on another machine from the app, and a plan approval.
- Whether other people would use it without Tailscale.

## Decide before the epic

1. **Who it is for.** Other people's phones need an alert relay that the project runs, because the push key cannot ship in
   the app.
2. **How a phone reaches the Mac.** Tailscale works for the spike's one user. Anyone else needs it too, or a relay.
3. **Whether reading on the phone counts as seen.**
4. **Android.** A native app, later or never.
