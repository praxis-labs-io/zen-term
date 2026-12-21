# Where ZenTerm goes next

**How much work does it take to participate in work I've delegated?**

That's the question I want to use to decide what belongs in ZenTerm. If a helper spends
an hour working and needs thirty seconds of my judgment, I don't want to spend ten
minutes figuring out what it's asking, finding the right build and getting back to the
agent that asked.

[Why I use ZenTerm](why-zenterm.md) is an account of what works for me in 2.1. What
follows is a bet about what might be worth building for someone else.

## Three different bets

### Thesis A: The best terminal for agentic development

ZenTerm wins through clarity, navigation, performance and deeply integrated agent workflows.

If most of the time I lose is in finding the right pane, reading status or getting back
to my editor, a shortcut that removes a trip through a picker can be worth more than a
new kind of pane.

### Thesis B: An agent-independent development environment

ZenTerm brings the conveniences of Claude and Codex desktop applications to developers who want to retain the shell, their existing tooling and their choice of agents.

I want to switch from Claude Code to Pi, hand a review to a helper and inspect the result
with my own tools. The test is what I have to set up, explain or give up each time I
change agents.

### Thesis C: A programmable workspace for human-agent collaboration

ZenTerm provides the execution, presentation and coordination primitives through which humans and agents construct their working environment together, as the work demands.

If the cost is in getting from what an agent produced to a decision I can make, let the
agent make a small interface for the task at hand. Give me a way to act on the result
and send my decision back to the right place.

## What I'd bet on

I'd protect the first, keep the second as a constraint and test the third. A great
terminal has to earn its place on a day when I don't use an agent at all. And if a
workflow breaks the moment I change agent providers, I've traded one dependency for
another.

## Build the handoff, not the dashboard

A board for planning ten tickets and a page for comparing voice takes have almost
nothing in common as designs. That's a good reason to keep both designs out of ZenTerm.
An agent can write HTML. What it needs from the host is a reliable way to put a choice
in front of me, learn what I chose and leave me in control of what happens next.

What capabilities would make it easier for an agent to construct exactly the pane you need, without us having to anticipate what that pane is?

For example:

- An established lifecycle for temporary agent-created interfaces.
- A reliable, permissioned communication channel between a page and its owning agent.
- Structured delivery of human decisions back to the agent.
- Workspace-aware storage for interfaces that should survive a session.
- Explicit ownership between an agent, its processes and its presentation surfaces.
- A way to promote a useful temporary interface into a reusable workspace tool.
- Clear privacy and permission boundaries around human-only interactions.
- Consistent discovery and recovery of the work an agent has left for you.

These are directions to investigate, not eight features to ship.

**What 2.1 gives us:** `zen` can start a helper, open a page beside a conversation, read
it and take a snapshot. A local or loopback page can send a value to its parent through
`window.zen.send`. A page can close with the agent that opened it or outlive that pane.
A sign-in float has stricter rules than a preview. We have enough to try this without
inventing a UI language or a plugin system.

**What I'd test next:** Take a real decision that spans an interruption. A helper makes
two versions of a screen. I open the comparison, get pulled away, and come back after
one build has changed. Can I tell which revision I'm looking at, who needs the answer
and whether the choice still applies? Can I inspect the running build, reject both
versions and return to the conversation without transcribing a branch name or a URL?

That one exercise should tell us where the responsibility belongs:

- **The page owns the question.** Let the agent choose the form: a comparison, a map of
  dependencies, a sound player. If a better page solves the problem, leave the app alone.
- **ZenTerm should make the relationship clear.** If I lose the thread, try a path from
  the agent to the work it started and back. Show what's waiting for me and what's gone
  stale. Don't make me monitor a second inbox.
- **I own the decision.** A message from a page is data, not proof that a person approved
  an action. Keep credentials and permission prompts out of agent reach. A closed page,
  a timeout or an answer about an old build must never count as consent to a new one.
- **The work should last as long as I need it.** A comparison can disappear. The decision
  might belong in the pull request. A review tool I use every Friday might be worth
  keeping. Find out what people want to keep before building a library of reusable tools.

## What would change my mind

I know I prefer my own setup. I don't know how much of that preference is familiarity.
I'd like to see developers who know their own tools well try the same work in those
tools and in ZenTerm. Let them use their scripts and shortcuts. Count the setup cost
once, then compare the next few runs.

Use real work: reconcile a plan from several helpers, compare creative work, and take
over a remote sign-in. Compare the planning page with Linear and a written summary, the
asset page with a browser beside a terminal, and the whole interaction with Herdr, Rex
or an agent desktop. Keep the agent and task the same where possible. Give each tool
credit for the parts it does better.

Watch for the moment a person has to connect the dots. How long from the request for
input to seeing the right result? What did they have to copy, find, ask again or script?
After an interruption, did the right agent get the right answer? Include the time the
agent spent building and repairing the interface. A page that saves me a minute and
costs five to nurse through a task has to justify those five.

If people prefer a short answer in the terminal, give them one. If a browser beside the
shell works as well, don't build a deeper page framework. If the biggest gain comes from
getting to the right helper in one motion, put the effort into navigation. If only my
setup benefits, keeping ZenTerm small and personal is a good outcome.

I wouldn't use a longer feature list or another supported platform as evidence that
we've answered the question. The next thing worth building is the one that lets me
step into a piece of work, make a decision and step out without becoming the messenger
between my own tools.

[How to describe ZenTerm 2.1](positioning.md)
