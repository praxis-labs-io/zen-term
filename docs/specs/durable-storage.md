# Durable storage: the user's ZenTerm home

**ZenTerm is a client of the user's work. The work must remain useful without ZenTerm.**

Decision for new features on macOS and Linux. One foundation change, not a new workspace model or a migration of existing app state.

## What belongs in `~/.zenterm`

Ask what the user would want to keep if they uninstalled the app. A checkout with uncommitted edits belongs here. So does the source of a comparison they chose to keep. The live preview server, its access token and the scroll position of its window do not.

| Data | Owner and location |
| --- | --- |
| Work the user keeps | Files under a feature-owned namespace in `~/.zenterm`, or at a location the user chose. Git owns checkout contents and registration. |
| Settings and launch recipes | Existing configuration. Saving an arrangement does not copy its work. |
| Live layouts, recovery journals, private decision records | Platform app state. On Linux keep the [XDG contract](linux/plan.md) for config, state and runtime. |
| Sockets, caches and search indexes | Runtime or cache locations. Losing an index cannot lose user work. |
| Credentials and live capabilities | Outside the store. Never restore authority from a file. |

The home is per user on the machine that owns the files. Resolve it from that machine's absolute home, never the current folder, a repository, an XDG override or the connecting client's home. An unknown home means unavailable. No fallback writes. A remote path is not a local I/O target. No replication or cross-machine merge is implied.

## Identity and lifetime

A durable workspace identifies a body of work by owning machine and an opaque, stable workspace UUID. It is not a recipe ID, session key, Git registration, title or path. A session can have no durable workspace. Creating a terminal must not create a durable record.

For example, two sessions and a linked checkout can refer to the same workspace. A saved comparison can belong to that workspace and name the checkout and session that produced it. Reusing a folder or branch does not establish that relationship. Consumers must carry an explicit binding, not infer one from matching paths. How a user creates or changes that binding belongs to the workspace features.

- [Sessions](workspace-sessions.md): closing a session, expiring history or removing a recipe cannot delete kept work. Removing a checkout follows Git's rules and must not cascade to other namespaces.
- [Context](workspace-context.md): keep a saved Page source separate from a decision about a particular revision. A file can describe a decision, not prove who made it. Revalidate references and authority on reopen. Missing or offline sources do not mean deletion.

This change defines the boundary. It does not allocate workspace IDs, add a registry or decide which sessions share context by default.

## Contract for feature authors

1. Name the namespace, owning machine, writer, retention and explicit deletion action. No store-wide cleanup. Resolve paths without creating anything. Create directories on demand with owner access. Leave existing permissions and unrelated contents alone.
2. Prefer native files a person can open. Version ZenTerm-owned structured formats per feature. Validate before replacement, preserve unknown newer formats and keep a recoverable original through upgrades. A feature that needs concurrent editing must define conflict handling; atomic replacement alone cannot prevent lost updates.
3. For local ZenTerm-managed records, use validated single path components under the managed root. Reject traversal and symlink escapes. Create private files, write a unique sibling temporary file, finish and sync it before rename, and clean up on failure. A failure before rename leaves the previous file intact. Report errors, including any failure to confirm persistence after rename. This is a single-file guarantee, not a transaction across records.
4. Treat content as untrusted input, including after restore from backup. No execution, permission grant or authenticated answer follows from file presence. Use the owning service for privileged transitions. The filesystem is not a sandbox against other processes running as the user.

## One ticket: establish the durable storage contract

- Put pure path derivation in `zenterm-core`. Route the existing WorktreeKit worktree root through it, preserving `~/.zenterm/worktrees`, checkout naming, remote behavior and Linux CLI builds. No checkout moves or new files at startup.
- Provide a small local managed-file writer with the guarantees above. Keep I/O off the UI thread. Do not wrap Git operations in the record writer or expose a general file-write command.
- Prove path parity, unavailable homes, side-effect-free lookup, private creation, containment, replacement and failure preservation with isolated tests. Exercise the existing worktree caller. No live machines or user data in tests.
- At ship, fold the implemented contract into [architecture](../architecture.md), point both workspace specs there and retire this spec. Leave feature schemas, migration of existing stores, sync, indexing and workspace UI to their consumers.
