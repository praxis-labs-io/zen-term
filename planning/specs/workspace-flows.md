# Workspace flows: five ways to start working

Part of the [shared workspace plan](workspaces.md). That plan holds the model, and [Sessions](workspace-sessions.md) and [Context](workspace-context.md) hold the details. This spec draws the paths a person takes through them, and lists what the flows add or change.

**Proposed.** Nobody has approved these interactions, and no high-fidelity design starts until someone does. The work is on hold through step 6 of the [house move](house-move.md).

A session starts with a shell unless the person asks for a setup or returns to earlier work.

| Flow | Already in the specs | What the flow adds |
| --- | --- | --- |
| 1. Shell | [Start with a shell](workspaces.md#start-with-a-shell), [Resolve a new session once](workspaces.md#resolve-a-new-session-once) | Nothing |
| 2. Workspace | [What the user sees](workspaces.md#what-the-user-sees), [Workspace actions](workspaces.md#workspace-actions) | Nothing |
| 3. Setup | Saving and launching a recipe, in [Sessions](workspace-sessions.md#save-by-using-the-workspace) | A setup belongs to the person and starts in any folder |
| 4. One click | [Return](workspaces.md#workspace-actions), for what selecting a workspace shows | A setup pinned to a workspace, and where each launch lives |
| 5. Recovery | The table that opens [Sessions](workspace-sessions.md), and [Sessions and recovery](workspace-sessions.md#sessions-and-recovery) | Nothing |

**Setup** is this spec's word for what the other specs call a recipe. "Recipe" means little to a person using the app, and "layout" leaves out the commands a setup runs. The name is still open, as [the first review](workspaces.md#first-review-decisions-before-tickets) says.

In each diagram, a box is the person's action, a slanted box is a check ZenTerm makes, and a rounded box is where the person lands.

## 1. I just want a terminal

```mermaid
flowchart LR
    new["New Session in ~/Dev/app"] --> check[/"Check folder: no workspace found"/] --> shell(["Shell ready, no setup required"])
```

## 2. I want ZenTerm to remember this project

```mermaid
flowchart LR
    use["Use this session in ~/Dev/app"] --> create["Create Workspace: confirm App and its folder"] --> same(["Same shell, now part of App"])
```

The next time a shell opens, the starting folder decides:

```mermaid
flowchart TD
    open[/"Open a shell: ZenTerm checks the starting folder"/]
    open --> inside(["App, Sources: inside ~/Dev/app"])
    open --> linked(["App, feature-x: a linked worktree elsewhere"])
```

## 3. I want my tools in a different folder

```mermaid
flowchart LR
    arrange["Arrange tools: editor, agent, Git"] --> save["Save Setup: Development"] --> library(["Personal library: a reusable starting point"])
```

The same setup then starts in two places:

```mermaid
flowchart LR
    app["Development in App, ~/Dev/app"] --> bound(["Fresh tools, in workspace App"])
    scratch["Development in scratch, ~/Experiments"] --> unbound(["Fresh tools, no workspace, nothing registered"])
```

**The setup says what to launch. The destination says where.** Running tools and conversations are never copied.

This differs from the specs in two ways:

- **Where a setup is kept.** Here it goes in the personal library, apart from any workspace. Sessions keeps a recipe in the `workspaces` configuration, and the shared plan keeps launch settings in config. Separating a person's setups from a workspace's identity is a stated preference, not a decision to move existing config into library files.
- **What folder it starts in.** Here the person picks the folder at launch. A recipe has a home folder of its own.

## 4. I want my configured workspace to open as before

Pin the setup Development to the workspace App. The familiar launch stays one action, and New Session stays a plain shell.

```mermaid
flowchart LR
    plain["New Session in App"] --> shell(["New shell in App's home folder"])
    pinned["Launch App, Development"] --> setup(["New setup session: editor, agent, Git"])
    existing["Open App review"] --> switch(["Switch to App review, nothing launches"])
```

Each of the three has its own control wherever a person can launch:

| Result | Sidebar | Picker | Command palette |
| --- | --- | --- | --- |
| New shell | App, ＋ | New Session in App | New Session: App |
| New setup session | App, Development | App / Development | Launch: App / Development |
| Switch to a live session | App, the open session | Open / App review | Switch: App review |

**Opening a matching folder never runs startup commands.** Only a launch the person names does.

**Selecting App itself shows its sessions.** This is a recommendation, and it agrees with [Return](workspaces.md#workspace-actions). The pinned setup keeps its own one-click launch, so moving around never starts a process.

This differs from Sessions, whose sidebar lists live sessions only. Here the sidebar also launches a pinned setup.

## 5. I want yesterday's work back

```mermaid
flowchart LR
    live["Open, App review: still running"] --> switch(["Switch: same running programs"])
    closed["Recently Closed, App review: ended yesterday"] --> resume(["Resume: last arrangement and pages"])
    pinned["App, Development: launch the pinned setup"] --> fresh(["Start fresh: new processes and agent"])
```

## Preferences behind the flows

These come from the maintainer, and are newer than the specs.

- Many sessions need only a project folder, plain shells and continuity, with no saved setup.
- A person configures a workspace once. New sessions join it by folder or Git worktree unless the person opts out.
- A session is live work as well as something to recover.

Broader knowledge or memory, context injected at startup, and automatic publishing are deferred. There is no general context engine.

## Build the smallest useful part first

This is a suggestion. It narrows the first implementation that closes the [shared plan](workspaces.md#first-review-decisions-before-tickets).

1. Register the current folder as a workspace without restarting the session.
2. Open another plain shell beneath it.
3. List both under one workspace, and switch between them by stable session key.
4. Opt a session out.
5. Restart, and find every binding intact.

It needs no setup, no close journal and no decisions. It is about 3 to 5 pull requests (**inferred**): shared folder matching, the saved identity with a schema every writer understands, attach and list in the app and `zen`, minimal navigation, and the same rules for Git worktrees.

Once the hold ends, watching a real comparison handoff can run beside it. That is the first step in [Context](workspace-context.md#build-in-steps).

## Settle where each rule lives before writing tickets

`AGENTS.md` puts a rule both apps need in `zenterm-core`. Sessions names Swift types to extend instead, such as `WorkspacesParser` and `LayoutMerge`. This split is a suggestion:

| Part | Owns |
| --- | --- |
| `zenterm-core` | Which workspace a folder belongs to, schema and migration rules, recovery transitions, whether a handoff is still valid, retry and ordering |
| Each app and `zen` | Git and filesystem facts, whether the person is looking, views, reading and writing |
| The server | The versioned record of each machine's sessions |
| The app that asked | Private decisions, in the first version |

Private records never go in `~/.zenterm`. [Durable storage](../../docs/architecture.md#durable-storage) says where they go.

### What the core move already covers

None of these blocks the matching rules or the design. `core/ownership.json` has each ticket's rule.

| Tickets | What to do |
| --- | --- |
| ZEN-1604, ZEN-1608, ZEN-1610 | Land them first. They are reusable. ZEN-1604 may need a grouping layer on top, not a new order |
| ZEN-1621 | Land it before two apps can write recovery records |
| ZEN-1622, ZEN-1628 | Plan them together with binding and restore. Keep the session key apart from the workspace ID, and never match a restored session by path |
| ZEN-1629, ZEN-1632 | These change the most, because they hold the sidebar's rows and the picker's groups. Port today's behavior, keep each kind of row separate, and don't assume a configured entry is a live session |

Reattaching at launch stays separate from Recently Closed.

## Done, seen and decided are three things

- **Seen stays out of Context.** An agent's Done mark says nobody has looked at its finished turn. Clearing it never answers a pending question.
- **Each turn needs its own acknowledgment.** The core defines the transitions, each app says whether the person is looking, and the server keeps one acknowledgment per turn. Then a late clear from one app can't take down a newer turn's mark. Today a mark that one client of the server clears is cleared in the others ([architecture](../../docs/architecture.md)).
- **A phone can answer later, never on its own.** It sends a proposed answer to the app that asked. That app checks it again, records it and confirms. The phone never reports success while that app is out of reach.

## Open questions

1. Does selecting a workspace show its sessions, or launch something?
2. Does an existing configured workspace migrate to a pinned one-click setup, or does it open a plain shell by default?
3. Does a setup hold fixed folders, or folders relative to where it starts?
4. How does a person move between several live sessions of one workspace?
5. What does an ambiguous match look like, and where does a person opt out?
6. What happens to kept work when a workspace is removed, and for how long?
7. What may a phone answer, and should seen on one device count on every device, as it does today?
