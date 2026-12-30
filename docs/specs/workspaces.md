# Workspaces: what stays when the session ends

**Draft for review.** The [durable storage contract](../architecture.md#durable-storage) has shipped. The workspace model, recovery, handoffs and user library below are proposals. This is the shared plan for two epics: **Workspaces & Sessions** and **Workspace Context**. The [Sessions](workspace-sessions.md) and [Context](workspace-context.md) specs hold the implementation details.

## Start with a shell

I open a folder and start working. I don't have to name anything. If I close the session, I can recover it. If I like the arrangement, I can save a recipe. Neither action puts this work in a permanent collection.

A week later I have two sessions for the same release: a build in the main checkout and a comparison in a worktree. I create a workspace called **Release** from the first session and attach the second. Both see the same kept comparison. Another session in the same folder is for a support request. It sees neither the comparison nor the pending decision through ZenTerm.

A helper on Linux produces two builds. I close the comparison Page. When I come back, ZenTerm still knows which versions I was asked to compare. I choose B. The decision stays with those versions, even if the helper exits. I keep the comparison source with Release. I also want the comparison layout for my next project, so I save a clean template to my library.

Months later I remove Release from my workspace list. Its files remain on disk. I can start a new comparison from my template without reopening Release, contacting the helper or inheriting the old answer.

## Decide what owns each thing

| Thing | Question it answers | Lifetime |
| --- | --- | --- |
| User library | What can I reuse across my work? | Until I remove the asset, independent of workspaces |
| Workspace | Which body of work does this belong to? | Across sessions, recipes, agents and checkouts |
| Recipe | How should a fresh session start? | Until I remove the setup from config |
| Session | What am I doing in this arrangement? | Live, then recoverable after close |
| Worktree | Which files am I editing in isolation? | Git registration, not the branch name |
| Result revision | Which output did I inspect? | A fixed reference; the source can become unavailable |
| Handoff and decision | What was asked and what did I choose? | Private record independent of the presenting Page |

A Page is a view, not an owner. Its source might be temporary, a kept workspace artifact or a user template. Its current navigation belongs to the session. An answer belongs to a handoff. Saving one does not save the others.

## Workspace identity and actions

**Proposed default: explicit membership.** A workspace has an owning machine, an opaque UUID, a display name and an optional starting folder. It needs no repository. It can contain references to multiple repositories and results from other machines. In the first release, attached sessions belong to the owning machine. Referencing a remote result neither copies it nor enrolls a remote session.

- **Create or attach.** From a live session, name a new workspace or select an existing one. Keep the session running. One session has zero or one workspace; many sessions can share one. Store the binding by ID, not by folder. A workspace can have zero live sessions.
- **Return.** Selecting a workspace shows its open sessions, recoverable sessions and kept work. Select a session to switch or resume. Start a fresh session there with a shell or a recipe. Opening a folder outside that flow never guesses a binding. Existing find-or-open commands retain their targeting rules.
- **Save a setup.** Save captures launch intent, not workspace membership. Launching a recipe from Saved starts unbound; launching it within a workspace binds the new session there. A fresh launch never consumes recovery history.
- **Detach or change workspace.** Future publications use the new binding. Prior results, questions and decisions stay put. Revalidate access on each operation. Moving a tab does not move its published work or grant the destination access to it.
- **Close and resume.** Keep the binding in private recovery state. Restore it if the same workspace exists. If removed, offer an unbound restore. If the owner is offline, show unavailable rather than concluding it was removed. Expire ordinary history after 30 days; linked checkout recovery follows its registration.
- **Remove from the list.** Explain what stays. Detach sessions without stopping programs, retire the binding and keep the files. No new operations against the retired identity. Keep prior decisions read-only under their retention policy; close pending requests to new answers. Reusing a name never reconnects old work. Permanent deletion and importing orphaned files need their own explicit flows, not a side effect of removal.

Use distinct fields for `session` (the existing live layout key), `recipe` and the durable workspace identifier. Keep the public `workspace` commands compatible. A legacy workspace configuration becomes a recipe, never proof of membership. An ID identifies a record; it is not authorization.

## Storage: workspace work and personal assets

`~/.zenterm` is a **user home**, not a folder that belongs to one workspace. The split below is by ownership. Only `worktrees/` is an existing namespace. Other paths illustrate the proposal, not a schema to create at startup.

```text
~/.zenterm/
  worktrees/                            Git checkouts
  workspaces/<workspace-id>/            work kept for one workspace
    comparisons/release/                source and selected inputs
  library/                              assets available across workspaces
    templates/comparison/               reusable Page starting point
    components/build-card/              reusable part of a Page
```

The library is per user on the owning machine, not a sync service. A user can keep an asset without creating a workspace. Leave room for other user assets without inventing a plugin system, registry or directory for each possible kind. Shipped templates stay app resources. A user variant must not overwrite one or disappear on app upgrade.

| Action | What it creates | What it must not do |
| --- | --- | --- |
| Keep a comparison | Workspace-owned source and the inputs selected for preservation | Claim a live URL is a saved build or record an answer |
| Save as template | A separate user-owned starting point with example inputs or empty slots | Copy workspace data, secrets, live routes, decision IDs or permissions by default |
| Use a template | A new editable instance in scratch or a chosen workspace | Change the original or reconnect the old agent |
| Reuse a component | A copy of a selected component revision in the new instance | Make old Pages depend on a mutable library file |

Start with copies, not live dependencies. Editing or deleting a template must not change existing Pages. Require a review of included files and inputs before promotion. For arbitrary HTML, do not promise automatic sanitization: require a prepared reusable source or let the user create a clean variant. Treat imported content as untrusted. No discovery action runs code.

Use the [storage contract](../architecture.md#durable-storage) for managed files. Feature owners define formats, conflict handling and deletion. Keep launch settings in config, recovery and authoritative decisions in private state, and credentials out of the store. A workspace folder is not proof of identity or access. No global index is required to read kept work.

## Context: one decision that survives interruption

Start with a comparison, not a general knowledge graph. Publish two immutable revisions and a question scoped to the workspace and task. A Page can present it; a ZenTerm control accepts the answer. The originating app serializes answer, withdrawal and supersession. It records the decision before reporting success. A retry returns the existing decision.

If a required build is offline, suspend answering. If it changed, require a new question. If the requester exited, show that there is no live recipient. Never deliver to a replacement process in the same pane. Another agent can read relevant history only through a scoped grant, not by inheriting a folder or guessing an ID. Selecting B is not approval to execute, deploy or merge.

## Delivery plan

The rows are milestones, not tickets. Split each into reviewable changes using the detailed specs. The shared dependency is a working workspace binding, not completion of all session features.

| Order | Owner and scope | Done when |
| --- | --- | --- |
| 0. Shipped | Durable storage | Worktree locations are unchanged. Managed local writes have a tested contract on macOS and Linux. |
| 1. Model | Workspaces & Sessions: identity, attach, list, detach and remove | Two sessions can share a workspace; a third in the same folder stays separate. Restart, rename and removal preserve the right relationships and files. |
| 2A. Launch and recover | Workspaces & Sessions: recipes, exact targeting, close journal, resume, agents and Pages (Sessions 1–8) | Fresh launch and resume produce different, predictable results. A failed restore is retryable. Old config and scripts work. |
| 2B. Keep and decide | Workspace Context: observe a real handoff, keep one source, bind revisions, record and retrieve a choice (Context 1–3) | Close the Page, restart, verify the builds and answer once. A stale request, offline source or replacement agent cannot receive an invalid answer. |
| 3A. Checkouts | Workspaces & Sessions: Git discovery, copy and recovery (Sessions 9–13) | An external checkout appears once. A reused path never recovers a different checkout's session. Removal leaves kept work alone. |
| 3B. Reuse | Workspace Context: test a second domain, then try one personal Page template | Start a comparison in another workspace without the first workspace's data or authority. Remove the template and reopen both instances. |
| Later | User library: components and other asset kinds | Add a kind when a second real workflow needs it. Define its inputs, ownership, portability and removal before shipping. |

Start observation for 2B now. After 1, run 2A and 2B in parallel. Git discovery needs exact session targeting; checkout recovery also needs resume. Reuse needs a kept source, not the full recovery system. No epic waits for a general asset library.

## First review: decisions before tickets

1. **Workspace creation.** Is an explicit attachment worth the extra step, or should saving a setup offer to create a workspace? Keep ordinary shells and folder opens free of automatic enrollment.
2. **Names in the UI.** Can a person distinguish opening a workspace, launching a recipe and resuming a session? Try a picker with two same-name sessions and one closed session before committing to labels.
3. **Removal and retention.** Agree how to find retained files, how long private answers last and how a user clears them. Do not expose removal until recovery and authority revocation are specified together.
4. **Checkout location.** Keep `~/.zenterm/worktrees` for this plan. The Sessions proposal for repository-local creation is a separate decision, not a prerequisite for workspace identity or recovery.

The first implementation should demonstrate one lasting relationship: create a workspace around live work, attach a second session, restart and find both without matching a folder name. Do not start by building a database or a template marketplace.
