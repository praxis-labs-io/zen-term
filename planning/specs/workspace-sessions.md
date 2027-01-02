# Workspace recipes, sessions and worktrees

**On hold** through step 7 of the [house move](house-move.md). Part of the [shared workspace plan](workspaces.md). A workspace groups related work. A recipe starts a fresh session. A session holds the running arrangement. A worktree isolates files. The current Save Workspace label below describes saving a recipe, not creating a durable workspace.

Start with a shell. Arrange the tools. Save once if the arrangement is worth repeating.
Closing and recovering work never require a save.

| Pick | Result |
| --- | --- |
| Open | Switch to that live session, including in another window. |
| Saved | Launch a new session from that recipe, even if three are open. |
| Recently Closed | Resume that particular session. |
| A linked checkout | Switch to its one session, resume it, or open a shell if it has none. |

No choice between resume and start fresh after picking. No separate Start Fresh, Update or Save As.

## The experience

### Save by using the workspace

1. Open a workspace, change into `~/Dev/zen-term`, run `nvim .` in the main pane,
   `claude` in the right drawer and `npm run dev` in the bottom drawer.
2. Save Workspace asks only for a name. Prefill the session name. Take home from the first tab's
   main terminal folder, falling back to the session folder. Keep the same running session.
3. Launch that row from Saved. It opens the arrangement with a fresh Claude conversation.
   The first session stays where it was. Both use the same files. Use a worktree for isolation.
4. Add a tab with another Claude conversation, put a tracker beside the first and close the
   session. Recently Closed brings back those conversations and the tracker in the right place
   if their sources are available. The stopped development server stays stopped.
5. Launching from Saved still gives the original arrangement. Only another Save Workspace
   replaces it with the current arrangement. No prompt on a normal repeat save.

Recipe names are unique per machine. A first save or rename that collides asks for another
name, never replaces by name. Open sessions inherit the recipe name and can share it. No
numbering. Rename Workspace on a live row names only that session. Distinguish identical
rows with existing context such as active tab, machine and folder, not invented names.

### Where things live

- **Sidebar:** live sessions in their machine sections. No saved status, closed parents or
  placeholders. A save, recipe edit or deletion does not move a row. Show linked checkouts
  under an open main checkout when grouped. Without one, show repo and branch together.
  A branch created from a linked checkout is a sibling, not a grandchild.
- **Workspace picker:** keep the machine-aware creation commands and Open navigation. Replace
  setup-first Add Workspace with Save Workspace on live work. Add Recently Closed as a top-level
  entry. Open follows live order across windows and machines. Saved lists this Mac's recipes in
  configured order, including those already in use. Search keeps the actions distinct.
- **Recently Closed:** nested, searchable, newest first, grouped by date. Show close time and
  machine when relevant. Include this Mac and connected machines. Hide disconnected history
  without erasing it. Return resumes; Escape returns to the previous query and selection.
  Reopen Last Closed Workspace performs the first eligible restore without opening the picker.
- **Settings → Workspaces:** keep collection management and precise editing without launching.
  Reorder, rename, edit home, layout, focus, folder overrides, startup commands and explicit
  environment overrides. Removing a recipe removes its setup, never files, running sessions or
  history. An unlinked session's next save is a first save. Recipe editing stays on the owning
  machine; a remote session is not a shortcut to writing a local recipe for a remote path.

## Model and persistence

| Record | Identity | Lives in | Lifetime |
| --- | --- | --- | --- |
| Recipe | Machine + stable recipe UUID | `workspaces` configuration | Until removed |
| Live session | Machine + `LayoutDocument.Workspace.key` | Owning machine's live layout | While open, including detached |
| Closed session | Session key + close generation | Owning machine's private history | 30 days from close, or until resumed |
| Linked checkout | Machine + Git common directory + worktree registration | Git | Until removed |

**Kept work is not session state.** Its location and rules are in
[Durable storage](../../docs/architecture.md#durable-storage). A durable workspace identifies a body of work
by owning machine and an opaque, stable workspace UUID. It is not a recipe ID, session key, Git
registration, title or path. A session can have none, and creating a terminal never creates one. Two
sessions and a linked checkout can share one. Resolve a new session through the [shared plan's
root rules](workspaces.md#resolve-a-new-session-once), then keep its binding across moves and resume.
The shared plan's first milestone owns allocation and binding. Closing a session, expiring history
or removing a recipe deletes no kept work. Removing a checkout follows Git's rules and touches no
other namespace.

A session has an optional recipe ID, not a dependency on a title, folder or array index.
A linked checkout session has a checkout identity instead. One linked checkout has at most
one session across windows and clients. Its latest closed state lasts for the checkout's
lifetime even after it ages out of Recently Closed. Never attach an old session to a newly
created checkout because it reuses a path or branch. Verify registration identity and refuse
uncertain matches. A temporarily inaccessible volume or machine is not proof of deletion.

### Recipes

Extend `WorktreeKit.Workspace`, `WorkspacesParser` and `WorkspacesWriter`, not the live
layout serializer. Keep the editable sections and existing simple fields. Add a stable ID
and a versioned representation for ordered tabs, split trees with ratios, drawer slots and
visibility, titles, launch focus and per-slot startup descriptors. Give reusable slots stable
IDs. A descriptor names a page source or a terminal launch (shell, supported interactive tool
or explicit command with an optional folder override). The default is to inherit home. New terminals in a saved
workspace inherit home unless given a folder. Changing directories during work does not
silently change the recipe home. Resume uses last directories, not launch defaults.

Read existing sections as recipes without a wizard. Keep title, order, folder, tabs, main
and drawer commands, focus, env and copy rules. Give old slots identities before allowing
multiple writers. Bind a legacy live layout only to an unambiguous matching entry. Preserve
unrelated text and comments. Back up before a format upgrade; validate and replace atomically
on the config queue. Never rewrite an unknown version, damaged file or stale revision. A
failed save leaves the running session and last good recipe intact. Handle an edit from a
second session or Settings by rereading before writing, not by replacing newer explicit edits
with stale values. Do not repurpose a deleted recipe's ID on name reuse.

### Every pane participates

Use the same two questions for every tab, split, drawer and pane float: what opens on a new
launch, and what can return after close? Neither depends on the tool being an agent.

| Content at save or close | Saved recipe launches | Recently Closed restores |
| --- | --- | --- |
| Page opened by the user | Its reusable URL or source file at save time, in the same slot | Last visited location, back/forward history and scroll when supported |
| `zen linear` | The interactive tool in its saved folder | Same tool and working context, with its last view if it exposes a durable reference |
| `lazygit` | Lazygit in the saved repo | Lazygit in the last checkout, not a promise to restore a selected commit |
| `nvim .` | Editor with its saved launch target | Supported editor session or reopen the target, not a reconstruction of unsaved buffers |
| `claude` and its tracker | A fresh agent without another session's tracker | That conversation with its own tracker, if available |
| Explicit server command | The saved command | A shell in the last folder; do not restart the server |

Use a shared slot contract for capture, fresh launch, resume and fallback. An interactive
launcher can reopen without a native resume token. A tool-specific adapter can add a durable
view or conversation reference. Only reopen a tool active at close, not one the user ended.
Identify the invocation, not just the executable: recognizing `zen linear` never authorizes
replaying other `zen` operations. Keep this distinct from a global tool float's own lifetime.

For pages, retain the original source behind a served file or remote forward, never the
transient port. A recipe gets a fresh navigation, not browsing history, cookies, sign-in
callbacks, one-time links or agent permissions. Session-only pages keep their relationship
in history instead. Let Settings edit a saved page's starting address just as it edits a
terminal's command. A page-only workspace saves without a terminal, using its session home.

**Capture intent, not process state.** Save the live arrangement and launch descriptors,
not scrollback, terminal addresses, session credentials, shell environment or agent IDs.
Use a shell or empty drawer where no reusable launch exists. Use a known launcher
or a supported, validated invocation from launch/shell integration. A foreground `node`
process does not prove the user ran `npm run dev`. Never scrape terminal text, replay shell
history or persist arbitrary arguments. Without trustworthy evidence use a shell.

Edit Startup Command is available only for an existing saved slot, including drawers.
A new pane joins on the next save. Explicit commands, including migrated commands, win over
inference until cleared. Moving a pane preserves its slot within the recipe; a tab moved to
another recipe cannot edit its source. Saving from one session never changes another live
layout. Explicit environment settings apply to future terminal launches, not running programs.

### Sessions and recovery

Keep `LayoutRecorder`, `LayoutSync`, `LayoutMerge` and `LayoutRestore` responsible for open
work. Version the layout when it carries references old writers would discard. Preserve the
newer-schema refusal for every writer, including headless `zen`. Do not use `LayoutCopies`
(the last remote layout seen on this Mac) as history.

| Event | Effect |
| --- | --- |
| Switch, hide, detach, normal app quit or last-window detach | Keep the live session. Use existing reattachment, not history. |
| Explicit workspace close, closing its last tab, or a window close that ends sessions | Confirm as today. Snapshot before destroying the tree, then end its programs. |
| Last tab moved elsewhere | Remove the empty container. Do not archive a second copy of moved work. |
| Worktree removal | Invalidate its recovery record on successful removal. Never create a new recent for deleted files. |
| Resume | Rebuild one closed session. Consume that close generation only after the live layout commits. |

Use a versioned, machine-owned history store through the server document seam, with a local
private fallback for direct mode. Keep a lightweight index and bounded per-session payloads.
Store the session reference, optional durable workspace binding, close time, recipe or checkout link, tab/pane tree, titles, last
folders, drawer and float state, active tab and focus, restorable page references and supported
agent resume descriptors. Keep private payloads out of config, logs, CLI listings and other
machines' persistent caches. Expire index entries and unreferenced payloads together.

Stage a snapshot before teardown; publish it only after the matching live generation closes.
Use version checks and idempotent transitions so two clients cannot resume twice. Reconcile
interrupted closes and resumes against the owning layout. A cancel leaves no history entry;
a failed capture must not silently lose work. A failed resume remains retryable. Closing a
resumed session records its new state, not a stack of copies. Launching a recipe never consumes
history. A missing recipe does not prevent recovery.

**Resume is not launch.** Never send closed records down the recipe rerun path. Allocate new
terminal addresses and remap parent/child relationships. Restore accessible directories, else
fall back to a valid home and report the missing location. For supported agents capture the
provider's exact conversation ID from a trusted integration while the pane is live, bound to
its machine, folder and run. First target: Claude Code with an explicit session ID, never
`--continue` or a guess from a directory. Respect prior user-ended programs. No ID, missing
tool or failed resume means a shell, not a new conversation. Do not restart build commands,
servers or one-off jobs.

Restore pages through `PageSurface` in their original slots. Reuse compatible WebKit state
from the private snapshot, falling back to the last safe URL or file. Restore an available
tracker beside its own agent using the saved page source and drawer state. Re-serve durable
files and rebuild forwards where possible. An expired temp file,
dead service or absent parent cannot be reconstructed from a URL. Show unavailable content
as such; never give a replacement shell or unrelated agent the old page's authority.

## Worktrees

**Git owns discovery.** Resolve from the saved home, live session folder or active terminal
for an ad hoc session, and from the invocation directory for `zen`. Use the main checkout
and canonical common directory from Git on that machine. A workspace inside a monorepo can
open at the mirrored subfolder if present. The copy rules are always rooted at the repo.

Keep the workspace picker's fold, branch/folder search and actions. Read once per repository,
not once per recipe. Show each closed checkout once under an eligible row, preferring an open
main checkout, then a saved entry. If only a linked session is open, expose siblings from
its repo without fabricating a parent. Include checkouts made by Git, Claude or other tools
wherever they live. With no open or saved entry, open the folder. No global scan.

**Alternative location, deferred.** Keep the current `~/.zenterm/worktrees` root unless the shared plan adopts the following proposal. **New Worktree** asks for a branch name. Use the existing default-base resolution. Create
under `<main>/.worktrees/<safe-branch-slug>` even from another worktree. Use a repo-local
Git exclusion, not an unsolicited tracked `.gitignore` edit. Check for tracked conflicts,
links, path escapes and slug collisions before checkout. Keep atomic claims, rollback and
existing checkout locations. Start one shell, no recipe tabs, commands or env overrides.
Linked sessions cannot Save Workspace. Keep lock, dirty, untracked, unreferenced commit,
ignored-file and running-program checks. Remove does not delete the branch. If removed
externally, mark open rows unavailable and let the user close them without killing unrelated
sessions. A failed remove must not discard recoverable state.

**Copying files.** Share Claude Code's [`.worktreeinclude` convention](https://code.claude.com/docs/en/worktrees#copy-gitignored-files-into-worktrees),
not a new ZenTerm format. Resolve Git-ignore patterns, including directory rules and negation,
against ignored, untracked files in the main checkout. Neither tracked nor merely untracked
files qualify. Exclude Git metadata, checkout roots and the destination from traversal.
Retain `WorktreeCarry` containment, no-overwrite and cleanup safeguards. Never execute file
contents. Report copied and skipped paths without exposing contents.

- New Worktree offers Set Up File Copying when absent (create a commented example and open
  it on request), or Edit when present. No copy picker in the workspace editor.
- Keep legacy `carry` working until the user approves migration. Preview exact translated
  repo-relative matches, including folder prefixes, escaped literal patterns and entries
  that cannot be represented. Preserve existing rules. Never widen a secret's scope silently.
  Migrate only confirmed entries after the file write succeeds. If multiple recipes disagree,
  do not union their secrets. Keep unresolved rules scoped to their source until resolved.
- Explain the transition in release notes, reference config and `zen` help and guides.

## Control and movement contracts

Keep `workspace` as the public CLI noun. Separate command intent rather than making scripts
that find a workspace start another one. These are proposed wire additions, not shipped verbs.

| Contract | Behavior |
| --- | --- |
| `zen list` and workspace results | Add `session` (live layout key), optional `recipe` ID and a distinct optional durable workspace ID. Keep existing fields. |
| Existing live selectors | Accept exact `session` as an alternative to title/path. Scope to machine. Multiple matches are `ambiguous`, never first match. Keep caller and no-fallback close rules. |
| `workspace.open` | Preserve find-or-open for existing callers. Add `new: true` for explicit recipe launch (`zen workspace open --new`). Saved uses that launch path. |
| `workspace.rename`, switch, move, close | Target one session, never the recipe. Close uses the same recovery path for app and headless writers. |
| `zen worktree list/create/remove` | Resolve Git without a configured entry. Keep explicit workspace selection, base options, `--open`, focus and copy report. Creation without `--open` writes no live session. |

Keep the pane-movement machine and window boundaries in [architecture](../../docs/architecture.md). Git grouping
uses open checkout facts, not recipe membership. A session move is not a close or save.
Coordinate with the existing block-move contract: keep its reorder semantics in this scope,
including merge across Macs. Independent worktree dragging is not required by this epic.

## Delivery

Each item is one independently reviewable PR. Land readers before writers. Do not expose a
new action until both its persistence and failure paths work. Update affected protocol,
architecture and config references with the implementing PR.

1. **Recipe storage and migration.** Extend the shared parser, writer and config loader.
   Done when legacy fixtures round-trip with stable IDs, explicit settings and comments;
   duplicate names, conflicting edits and unsupported versions cannot corrupt the file.
2. **Live identity and targeting** (1). Add layout references, schema gates, merge and exact
   session targeting in app and CLI. Done when same-name, same-folder sessions across windows
   survive reconciliation and only an exact target can resolve ambiguity.
3. **Launch from Saved** (2). Separate activation from instantiation, implement fresh slot
   launches, home inheritance and `--new`. Done when two launches have independent keys,
   focus and programs, and existing find-or-open scripts still work.
4. **Capture and Save** (3). Implement safe launcher provenance, slot matching, first save
   and repeat save. Done when the editor/Claude/dev-server example saves supported invocations,
   an unknown job becomes a shell and saving from one session leaves another live session alone.
5. **Settings and slot edits** (4). Done when a closed recipe can be managed without launching,
   correcting one drawer command survives a later save, and removal leaves sessions and files.
6. **Close journal** (2). Add history storage, transitions, expiry and failure handling across
   app and headless closes. Done when cancellation, concurrent writers, interrupted writes,
   offline machines, last-tab moves and 30-day pruning are deterministic with injected time.
7. **Restore and Recently Closed** (4, 6). Restore pages and interactive tools, nested picker and last-closed
   action. Done when ad hoc and saved sessions restore layout and focus, unavailable machines
   drop out and return, and a racing or failed restore neither duplicates nor loses a session.
8. **Agent and tracker continuity** (7). Capture exact Claude resume references and reconnect
   available pages. Done when two conversations in one folder resume separately, only A gets
   its tracker, and stale IDs, missing pages and stopped servers take the safe fallback.
9. **Git-first discovery and targeting** (2). Remove configured-parent gates in WorktreeKit,
   CLI, picker and sidebar. Done when an unsaved repo lists external worktrees once, closing
   the parent leaves no placeholder and duplicate open main sessions do not duplicate children.
10. **Checkout creation** (9). Keep the current root. Simplify the form and share destination logic with
    `zen`. Done when creation from a linked checkout makes a sibling, rollback preserves
    existing branches/files, old locations still open and no parent tools launch.
11. **Repository copy rules** (10). Implement `.worktreeinclude` resolution and shared copy
    reports. Done when UI and CLI agree on ignored directories, negation, tracked contents,
    escapes, overlapping rules, nested checkouts and existing destinations.
12. **Copy setup and migration** (11). Done when setup is discoverable, preview shows the
    changes, cancellation and failure preserve legacy behavior, and help explains the rules.
13. **Checkout-bound recovery** (7, 9). Done when repeated opens converge on one session,
    its state outlasts Recent, removal honors safeguards and reusing a path never restores
    the deleted checkout's conversation. Cover external removal and disconnected volumes.

**Cross-cutting acceptance for 3–8:** save a page in a split, `zen linear` in a tab and
`lazygit` in a drawer. Navigate the page after saving. Launching the recipe opens the saved
address; resuming the session restores the later page. Both routes open the two tools in the
right folders without replaying actions. Cover a page-only session, a missing tool, an
incompatible page state and a closed tool that must stay closed.

Use pure unit tests for parsing, capture policy, targeting, merge, ordering, path resolution
and lifecycle transitions. Scope integration smoke coverage to the shared live/CLI identity
contract (2), server close and resume (7), agent/page rebinding (8) and real Git creation,
copy and removal (10–13). Verify presentation, focus, keyboard routing and the end-to-end
workflow in a chat runbook. Before shipping, check a second connected machine and a legacy
configuration with no manual conversion.
