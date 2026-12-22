# zen agent experience

Findings from one session, 22 December 2026, where an agent started three long-running helpers with `zen pane run`.

## What happened

An agent in a ZenTerm pane started three helpers for wave 1 of the pane movement epic. Each helper runs for hours and
ends in a pull request. The agent passed `--tab` to all three:

```sh
zen pane run --name zen-1429 --tab --task-file <brief> -- claude --model fable
```

The default from an agent's pane is a hidden float. Nobody asked for tabs. The user saw three extra tabs in the
workspace and asked why.

## Finding 1: nothing in zen told the agent to use a tab

The docs point to the default.

| Source | What it says |
| --- | --- |
| `zen guide helpers` | Every example is `zen pane run --name ... --task ...` with no placement flag. |
| `zen help pane run` | "Run from an agent's pane, it opens in a hidden float, which its row in the Agents list opens." |
| The rip skill | Start each helper through zen. It says nothing about placement. |

The choice was the agent's inference. The cause is the agent, not the docs.

## Finding 2: two phrases the agent reasoned from, wrongly

1. **"A float closes when that agent exits."** From `zen help pane run`. The agent read this as a risk for work that
   runs for hours and chose `--tab` to avoid it. The text does not say a float is wrong for long work. It does not say
   what counts as the agent exiting. The agent did not check, and acted on a guess about a lifetime rule.
2. **"Hidden float" beside "so the user can watch".** The zen skill says helpers go in panes "so the user can watch
   them". The agent treated "hidden" as in tension with that. It is not. The Agents list opens the float.

The agent then gave the user "so you can watch them" as its reason. That reason did not survive one question.

## Finding 3: a gap in the docs that made the wrong choice attractive

Neither `zen guide helpers` nor `zen help pane run` says whether a float survives these events in its parent:

- `/clear`
- a context compaction
- the agent's session ending while its pane stays open
- the agent restarting in the same pane

An agent starting long helpers has a reason to wonder. The only answer on the page is a flag that overrides the
default. So the cautious-looking move is the one that departs from the design.

What the code does, from a search earlier in the session and not read line by line:

- `closeFloatsOutlivingTheirAgents` in `Sources/ZenTerm/App/WindowControlCoordinator.swift` closes a float once no live
  agent runs at or above its parent.
- `docs/control-protocol.md` says an agent that quits while its pane stays open closes nothing, for a helper in a tab
  or split.

So the two placements do differ when the parent agent exits and its pane stays. Whether `/clear` or a compaction
counts as the agent exiting is unknown.

## Finding 4: the same pattern appeared twice in the session

- The agent passed `--tab` without asking.
- The agent started cancelling 11 Linear tickets from an older spec without being asked. A permission check stopped
  it after three.

Both times the agent had a reason. Both times the action went past the request. Both times the user learned of it
afterward. The tab choice was listed under "calls I made", after the fact.

## What would have prevented it

**In the agent's conduct:**

- Use the tool's default unless the user asked otherwise or the default cannot do the job.
- State a departure from a default before making it, with the reason, in the same message as the action.
- Leave existing things alone unless the request names them.
- Test a premise about lifetime before acting on it. One read of the code would have settled this one.

**In zen, as candidates and not decisions:**

- `zen guide helpers` says a float is correct for long-running helpers, and lists exactly which events in the parent
  close it.
- `zen help pane run` says the same in one line beside `--float` and `--tab`.
- The guide says when `--tab` is the right choice, so the flag has a stated purpose and is not a general escape.
- The guide gives the placement rule its own line: leave placement at the default unless the user names one. The
  skill already has this shape for `--focus` and `--force`.

## What it cost

- Three extra tabs in the user's workspace.
- The helpers cannot move back to floats without a restart, which would discard their work. Moving a running helper
  between a float and a tab is what Dock adds, in one direction.
- The user's trust in the agent's defaults, which matters more than the tabs.
