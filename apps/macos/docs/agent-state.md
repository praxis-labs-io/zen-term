# Agents and attention

How ZenTerm knows an agent is working, blocked or done, and when it asks for the person.

## Where a state comes from

- **The agent's own report wins.** A program sends one with OSC 7501. While a pane has one, every guess below is ignored.
- **An agent with only background commands left is done to the person, and still working to everything else.** When a turn that started a command ends, Claude Code keeps reporting `working`, with a message such as `1 shell still running`. `is_turn_over` in the core reads that message. A later turn that starts none ends with `done`, whatever still runs. A helper stays Working, because its parent waits for it to stop, and Keep Awake still counts the agent.
- **Without a report, the terminal title and progress decide.** The rules are typed data in the app (`AgentRules`), never config.
- **No match means `idle`, never `blocked`.** A false alarm costs more than a quiet row.
- **Progress never adds an agent.** Build tools report progress too. It only moves an agent already listed.
- **`AgentRoster.identify` is the one way in.** A stronger source can rename an agent. A weaker one can't.
- **Only a fall from busy means a program left.** A pane read before its program starts has not been busy yet.
- **A drop from working to idle that no rule explains is held briefly,** because one missed title frame looks the same.

## When it asks

- **Seen means on screen, not focused.** A closed drawer or a hidden float keeps its mark.
- **An ask and a finished turn are different.** An ask marks the pane even when it has focus, and the agent's next state answers it. A finished turn waits only when nobody saw it, and looking at it is enough.
- **Only an agent's notification can ask.** One from any other program counts as a finished command.
- **`AttentionStore` is the one owner in a window.** Tab, workspace and window marks are the same fold over its surfaces. A new level is a call, not a new store.
- **A tab shows what its agent rows show,** except idle. Both read the same items.
- **A finished turn nobody saw is a label on the terminal,** `zen.turn-unseen`, so it survives a relaunch and clears in every app when one clears it.

## The Agents list

Only agents are at the top level. A helper or program sits under the nearest agent above it, through any pane between them. A program with no agent above it has no row.

## With no window open

Every window's store goes with the window. `ServerAgents` reads the server's reports instead, and the menu bar and banners use it. Only an agent that sends OSC 7501 is there.

## Setting up an agent

What an agent knows about `zen` is in the binary: `cli/Sources/AgentSetup/Shared`. The skill holds the rules, and each guide holds one kind of work. What differs by agent goes in `AgentContext`, never in a copy of the skill.

- **Setup never replaces a file the person edited.** It knows by digest: `shipped-digests.txt` lists every version shipped. A changed file needs its new digest there.
- **Nothing that runs on its own replaces a newer build's copy,** or two builds would undo each other in turn.
- **The OSC 133 marks around an agent's program are needed in pairs.** Ghostty drops an end with no start, and without the end an agent that exits early stays in the list.
