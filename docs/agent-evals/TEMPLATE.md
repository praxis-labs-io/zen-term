# Agent evals: YYYY-MM-DD

Copy this file to `docs/agent-evals/YYYY-MM-DD.md` and give each agent its own heading. Delete
this paragraph and every line that starts with "Guide:".

## AGENT

Two or three sentences for someone who reads nothing else: whether agents get stuck, the largest
cost, and the first thing to fix.

### Scorecard

Guide: for Claude, run `bin/agent-eval` and paste the table. It covers the 7 days before it runs.
`--until <ISO time>` ends the window elsewhere, and `--exclude-session <id>` leaves out a session
that tests `zen` itself. It saves the counts, session ids and an example of every hit in
`~/.local/state/zen-agent-evals/`, and fills the last column from the run before. Keep that folder
private. The script reads Claude Code transcripts only. For another agent, use the same measures
where its logs allow, and write "not measured" where they do not.

| Measure | This run | Previous run |
| --- | --- | --- |

One sentence on what moved, and whether a shipped fix explains it.

### Scope

- The window, the number of sessions and what was left out.
- Who read transcripts, and how many.
- What the counts cannot show.

### Findings

Guide: put the most expensive first. Read the transcripts behind the scorecard's examples before
you explain a number, because a deliberate test of an error counts as a hit. Label each claim
**measured**, **verified** or **inferred**. The repo is public: no session ids, private project
names or quotes from the user.

#### 1. What goes wrong, as a sentence

- **What happened:** what the agent tried, what `zen` answered and what the agent did next.
- **Cost:** minutes, turns or work abandoned, and over how many cases.
- **Fix:** one change, and where it goes: the product, the guide or the agent's own setup.
- **Should move:** the scorecard measure that shows the fix worked, or how to check it by hand.

### Smaller findings

One line each, with its fix.

### What works

What to keep as it is, with the evidence.

### Do first

Guide: at most three fixes, in order. Track them in Linear, not here. The next eval shows whether
they worked.
