# Workspaces: what stays when the session ends

**Draft for review.** The [durable storage contract](../../docs/architecture.md#durable-storage) has shipped. The workspace model, recovery, handoffs and user library below are proposals. This is the shared plan for two epics: **Workspaces & Sessions** and **Workspace Context**. The [Sessions](workspace-sessions.md) and [Context](workspace-context.md) specs hold the implementation details.

## Start with a shell

I open a folder and start working. I don't have to name anything. If it falls under a configured workspace, the new session joins it. Otherwise I can work without one. I can recover a closed session or save a recipe in either case.

I configure **Release** with the main checkout as a root. I open a shell under `Sources` and a comparison in a linked worktree outside that folder. Both join Release and share the kept comparison. For an unrelated support request in the same folder I choose to stay outside the workspace.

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

**Define a workspace explicitly. Associate new sessions by default.** A workspace has an owning machine, an opaque UUID, a display name and a set of configured folder roots. It needs no repository. One workspace can cover several repositories. Attached sessions belong to the owning machine in the first release. A remote result is a reference, not a copy or a remote session binding.

### What the user sees

Start with a shell. To create a workspace, confirm one home folder, prefilled from the session when possible. No root list, Git setup or matching options. Subfolders and linked worktrees need no setup. Offer **Add Folder to Workspace** for a second folder. Show the workspace name and let the user change it for a session or opt out. Ask for a choice only when the match is ambiguous.

### Resolve a new session once

Use the starting folder on the owning machine, not the active pane after launch. Apply these rules in order:

1. Honor an explicit workspace choice or opt-out. If the chosen workspace is unavailable, report it rather than substituting another.
2. Match the folder itself or its closest configured ancestor. Compare complete path components using the owning filesystem's rules. A nested root beats a broader one; `app` does not cover `app-old`.
3. If no directory matches, use Git's common directory and registered checkout relationship to match a worktree to a covered repository, including checkouts made outside ZenTerm. A root inside a monorepo covers the corresponding subtree, not the entire repository. Never match by branch name.
4. With no match, stay unbound. With equally good matches across workspaces, offer a choice; a noninteractive caller gets an ambiguity error. Several matching roots of one workspace count once.

Persist the resolved workspace ID or unbound state. A `cd`, tab move, root edit or restart does not reclassify a live session. Switching to an existing session and resuming a closed one use the stored association. Matching a root grants no agent access and never recovers prior session state by path.

### Workspace actions

- **Create or attach.** From a live session, name a new workspace or select an existing one. Keep the session running. One session has zero or one workspace; many sessions can share one. Store the binding by ID, not by folder. A workspace can have zero live sessions.
- **Return.** Selecting a workspace shows its open sessions, recoverable sessions and kept work. Select a session to switch or resume. Start a fresh session there with a shell or a recipe. Opening a folder outside that flow uses the same root rules. Existing find-or-open commands retain their targeting rules.
- **Save a setup.** Save captures launch intent, not workspace membership. Launching a recipe from Saved resolves its starting folder; launching it within a workspace binds the new session there. A fresh launch never consumes recovery history.
- **Detach or change workspace.** Future publications use the new binding. Prior results, questions and decisions stay put. Revalidate access on each operation. Moving a tab does not move its published work or grant the destination access to it.
- **Close and resume.** Keep the binding in private recovery state. Restore it if the same workspace exists. If removed, offer an unbound restore. If the owner is offline, show unavailable rather than concluding it was removed. Expire ordinary history after 30 days; linked checkout recovery follows its registration.
- **Remove from the list.** Explain what stays. Detach sessions without stopping programs, retire the binding and keep the files. No new operations against the retired identity. Keep prior decisions read-only under their retention policy; close pending requests to new answers. Reusing a name never reconnects old work. Permanent deletion and importing orphaned files need their own explicit flows, not a side effect of removal.

Use distinct fields for `session` (the existing live layout key), `recipe` and the durable workspace identifier. Keep the public `workspace` commands compatible. A legacy workspace configuration becomes a recipe, never proof of membership. An ID identifies a record; it is not authorization.

## Storage: workspace work and personal assets

`~/.zenterm` is a **user home**, not a folder that belongs to one workspace. The split below is by ownership. `worktrees/` and the `pages/` of a workspace exist ([Kept pages](../../docs/architecture.md#kept-pages)). Other paths illustrate the proposal, not a schema to create at startup.

A workspace's folder has its plain name, so a person can find it, and a short suffix when another workspace has that name. `workspace.json` in it records which folder it belongs to. A workspace ID goes in that file when IDs exist, and does not rename the folder.

```text
~/.zenterm/
  worktrees/                            Git checkouts
  workspaces/<workspace-name>/          work kept for one workspace
    workspace.json                      which workspace it belongs to
    pages/release/                      a page an agent keeps, with zen page new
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

Use the [storage contract](../../docs/architecture.md#durable-storage) for managed files. Feature owners define formats, conflict handling and deletion. Keep launch settings in config, recovery and authoritative decisions in private state, and credentials out of the store. A workspace folder is not proof of identity or access. No global index is required to read kept work.

## Context: one decision that survives interruption

Start with a comparison, not a general knowledge graph. Publish two immutable revisions and a question scoped to the workspace and task. A Page can present it; a ZenTerm control accepts the answer. The originating app serializes answer, withdrawal and supersession. It records the decision before reporting success. A retry returns the existing decision.

If a required build is offline, suspend answering. If it changed, require a new question. If the requester exited, show that there is no live recipient. Never deliver to a replacement process in the same pane. Another agent can read relevant history only through a scoped grant, not by inheriting a folder or guessing an ID. Selecting B is not approval to execute, deploy or merge.

## Delivery plan

The rows are milestones, not tickets. Split each into reviewable changes using the detailed specs. The shared dependency is a working workspace binding, not completion of all session features.

| Order | Owner and scope | Done when |
| --- | --- | --- |
| 0. Shipped | Durable storage | Worktree locations are unchanged. Managed local writes have a tested contract on macOS and Linux. |
| 0. Shipped | Kept pages, by workspace name and before workspace IDs | `zen page new` keeps a page every worktree of the repo finds with `zen page list`. Two repos of one name keep theirs apart. |
| 1. Model | Workspaces & Sessions: identity, roots, association, list, detach and remove | An ad hoc shell, a recipe and a linked worktree find the same workspace. Verify nested roots, ambiguity, opt-out, `cd`, restart and removal. |
| 2A. Launch and recover | Workspaces & Sessions: recipes, exact targeting, close journal, resume, agents and Pages (Sessions 1–8) | Fresh launch and resume produce different, predictable results. A failed restore is retryable. Old config and scripts work. |
| 2B. Keep and decide | Workspace Context: observe a real handoff, keep one source, bind revisions, record and retrieve a choice (Context 1–3) | Close the Page, restart, verify the builds and answer once. A stale request, offline source or replacement agent cannot receive an invalid answer. |
| 3A. Checkouts | Workspaces & Sessions: Git discovery, copy and recovery (Sessions 9–13) | An external checkout appears once. A reused path never recovers a different checkout's session. Removal leaves kept work alone. |
| 3B. Reuse | Workspace Context: test a second domain, then try one personal Page template | Start a comparison in another workspace without the first workspace's data or authority. Remove the template and reopen both instances. |
| Later | User library: components and other asset kinds | Add a kind when a second real workflow needs it. Define its inputs, ownership, portability and removal before shipping. |

This work, watching a real handoff for 2B included, is on hold through step 7 of the [house move](house-move.md). It starts with that observation. After 1, run 2A and 2B in parallel. Git discovery needs exact session targeting; checkout recovery also needs resume. Reuse needs a kept source, not the full recovery system. No epic waits for a general asset library.

## First review: decisions before tickets

1. **Names in the UI.** Can a person distinguish opening a workspace, launching a recipe and resuming a session? Try a picker with two same-name sessions and one closed session before committing to labels.
2. **Removal and retention.** Agree how to find retained files, how long private answers last and how a user clears them. Do not expose removal until recovery and authority revocation are specified together.
3. **Checkout location.** Keep `~/.zenterm/worktrees` for this plan. The Sessions proposal for repository-local creation is a separate decision, not a prerequisite for workspace identity or recovery.

The first implementation should demonstrate one lasting relationship: configure a root, open a shell beneath it and a linked worktree elsewhere, restart and find both by workspace ID. A third session that opted out stays separate.
