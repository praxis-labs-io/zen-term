# House move: one clean repo

After this, each part of ZenTerm has its own folder and its own short guide. An agent reads two short files at the root and knows what the parts are, where new code goes and where things stand. The move itself changes nothing a user sees.

This spec holds the decisions and the steps. The tracker page holds the progress. It is the kept page `house-move-plan`, which `zen page list` shows on the machine that runs the move. Counts are **measured** on `170a69dae`. A limit marked *proposed* is judgment.

> [!IMPORTANT]
> The move waits for a clean slate. Every open pull request is merged or closed, and no agent has unmerged work, before a single file changes folder.

## The steps

| Step | What it is | Done when |
| --- | --- | --- |
| 1. Clean slate | Finish, merge or close everything in flight | No open pull requests, no helper working, no worktree with unmerged work |
| 2. Release | Ship everything on `main` since 2.2.1 | The release is out and the installed app runs it |
| 3. Move | One pull request that only moves files and fixes paths | Both desktop apps build and pass every check, and no behavior changed |
| 4. Matching names | One pull request that sorts the Linux app into the Mac's feature folders | The same feature has the same folder name in both apps |
| 5. Ghostty fork | Our changes to Ghostty become commits in a fork | The Mac app, the Linux app and the server build from the same fork commit, and no patch file is left |
| 6. Docs | One pull request: new root files, a guide per part, old docs cut | Every doc is in the table below, and the doc checks pass |
| 7. Placement checks | One pull request: the phone and parity rules become checks | Breaking either rule fails the check |
| 8. How work happens | Scope the workflow from real sessions, then write it into the repo | Its own plan, after step 7 |

Three kinds of work wait:

- **[Sessions and context](workspaces.md)** wait through step 7. [Kept pages](../../docs/architecture.md#kept-pages) were the one part that went first.
- **New Mac features** wait until Linux has 10 or fewer commands pending. 56 of 113 are pending. Fixes carry on.
- **The rest of the core move** waits until after step 7. Work already started finishes.

## Step 1: Clean slate

Finish what is in flight, or close it. A branch open across step 3 gets a painful merge.

The iPhone app and its bridge went straight into `apps/ios` and `bridge/`, so neither moves again. The web page they started with stays out of the repo.

## Step 2: Release

Release from the clean slate. If something breaks after the move, the move caused it.

## Step 3: The move

```text
apps/
  macos/      ZenTerm, ZenTermMain, TerminalKit, PageKit, PaneKit, TabKit, and their tests
  linux/      everything in linux/ today
  ios/        the iPhone app
  android/    later
bridge/       what every phone app connects to
cli/          zen, the Swift libraries it shares with the Mac app, and their tests
core/         stays
vendor/       stays: the server and Ghostty
docs/         public docs
planning/     specs, ideas, research
bin/          stays
```

**Apps are named for their OS.** The bridge sits outside `apps/ios` because Android will need the same one.

**`zen` lives in `cli/`, not `core/`.** The core holds rules and runs nothing. `zen` is a program: it opens sockets, starts things and prints. It calls the core the way an app does. It shares `ControlProtocol`, `ServerKit`, `LayoutKit`, `WorktreeKit`, `AgentSetup`, `AppLog` and `Digests` with the Mac app, and builds for Linux.

**Two test folders go to `apps/macos/Tests` though `cli`'s code or tests use them.** `ServerKitTests` also tests `TerminalServer`, `ServerTerminalLink` and `MachineRenames`, which are in `TerminalKit`. `ZenTermTestSupport` checks for leaked terminal surfaces, so it needs `TerminalKit`, and the tests in `cli` link `TerminalKit` through it.

**The Mac app's `Core` folder becomes `Services`,** so core means one thing. The name changes in this step, with the move.

**What stays put.** `Package.swift` stays at the root, because Swift requires its targets to sit below it. `docs/config` and `docs/release-notes` stay, because the website and the tests read them there.

**A script rewrites the paths,** so a reviewer can check the pull request by running the script again. About 1,900 lines name a `Sources/` or `Tests/` path, and about 1,400 of them are in the lint baselines.

**The file list is made again right before the move,** because `main` keeps gaining files.

### What a path rewrite would miss

Each of these needs its own fix in the same pull request:

- **Files that find others by counting folders upward.** The move changes the depth. 7 Swift test files, 8 Rust files and `linux/Cargo.toml` do this.
- **Checks that expect one `Sources` and one `Tests`.** The move splits both between `apps/macos` and `cli`. That covers the ownership check, the warning, type size and test count checks, the server rule, the lint settings and the pre-commit hook.
- **CI's list of what counts as Mac code.** Editing `planning/`, `ROADMAP.md` or a part's `docs/` should skip the Mac tests.
- **Ignored paths.** `.gitignore` and `.worktreeinclude` name folders that move.

### What the move does outside the source tree

- **The website** fetches the license notices from `Sources/ZenTerm/Resources/` at the newest release. Its sync script needs the new path once a release includes the move.
- **Ghostty rebuilds once per machine.** On the Mac, its build writes files inside `TerminalKit`, which moves. On Linux, the build check includes the path of the Linux patch.
- **A test release build is part of this step.** A path the script misses would fail the build in most places. A release script might not fail until a release.

## Step 4: Matching names

The Mac already sorts its code by feature: `Agents`, `Machines`, `Palette`, `Panes`, `Sidebar`, `Tabs`, `ToolFloats`, `Workspaces`. Linux keeps about 60 files in one `chrome/` folder, with the feature in the file name.

- **The Mac's feature names win.** Linux files move into matching folders: `panes`, `sidebar`, `palette`, `tool_floats`, `machines`, `pages`.
- **Casing follows the language.** `ToolFloats` in Swift, `tool_floats` in Rust.
- **Only features match.** GTK and AppKit code does not pair up file for file, and forcing it would add empty files.
- **Files both apps use move to `core/`.** The Linux app reads its page styles, page scripts and icons from the Mac app's folder, so after the move one app would depend on the other. Swift bundles files only inside its own targets, so the Mac may take them through `ZenTermCore`.
- **It is separate from the move** because Rust imports change with the folders. The move stays a pure move.
- **The iPhone app's code says ZenTerm, as the phone does.** Its folders, targets, Apple ID and the bridge's state folder take the name in a pull request of their own, before anyone else has the app. iOS treats a new Apple ID as a new app.

### Before the first folder is renamed

Two gaps are older than the move. A renamed folder sets off the first one, so both are fixed before anything else in this step.

- **Three checks pass when a folder they read is missing.** They are `bin/lib/serverkit_chrome_rule.py`, the copy rules in `bin/lint`, and the folder list in `bin/check-warnings`. Done when each one fails if a folder it lists is missing or has no source files.
- **CI skips the Linux app when a change touches only the Mac files it uses.** They are `apps/macos/Sources/ZenTerm/Resources/`, `cli/Sources/AgentSetup/Pages/markdown/` and `apps/macos/Sources/ZenTerm/UI/ProcessIcon.swift`. Done when the `linux_app` filter in `.github/workflows/ci.yml` names every file outside `apps/linux` and `core` that the Linux app or its tests read.

## Step 5: The Ghostty fork

ZenTerm changes Ghostty through patch files that each build applies. There are 10: 8 in `patches/`, 1 in the Linux app and 1 in `zen-server`. Each one becomes a commit in a thin fork, and every build pins that fork.

- **It gets its own short plan first.** The plan settles where the fork lives, how we merge a new Ghostty into it, and how a change to it gets reviewed.
- **It comes before the docs** because the docs step writes the Ghostty guide. Written earlier, the guide would describe patches that are about to go.
- **It comes after matching names** because both change how the Linux app builds.
- **It changes two repos.** `zen-server` and this one each move to the fork in their own pull request.

## Step 6: The docs

### Who each folder is for

| Folder | Reader | Holds |
| --- | --- | --- |
| `docs/` | People who use ZenTerm or build against it | Config reference, release notes, the `zen` and Neovim protocols, contributing |
| Each part's own `docs/` | Whoever is changing that part | How it works and its traps |
| `planning/` | Maintainers | Specs, ideas, research, agent evals, product notes |

`docs/config` keeps its path, so the website keeps working. The repo is public, so `planning/` is separate but not private.

**Ideas get a folder.** `planning/ideas/` holds work worth coming back to. Each one opens with its status, the date, why it stopped and what would restart it. `ROADMAP.md` links to the folder.

### The rules

1. **Root `AGENTS.md` holds what stays true.** The parts, how they depend on each other, where new code goes, and the rules every part shares. No state.
2. **`ROADMAP.md` holds what is true now.** Where each part stands, what to assume, and what is on hold. No dates and no ticket lists, because the repo is public.
3. **Each part has a short `AGENTS.md`.** How to run it, how to see a change, and what the code can't tell you. Longer notes go in that part's own `docs/`.
4. **One rule, one place.** If a check enforces it, the check's message explains it and the doc drops it. The few rules that shape a design stay as one line each, such as who may use Ghostty and WebKit, and never blocking the main thread. Learning those from a failed check is too late.
5. **The change that makes a doc wrong fixes it,** in the same pull request.
6. **Why goes in the repo.** A ticket holds the change and its done-when lines, and links to the doc.

Some agents load only the root file, so it says which guide to open before touching each part.

### Where new code goes

This table goes in root `AGENTS.md`.

| If it | It goes in |
| --- | --- |
| decides something: an order, a name, a state, a refusal | `core/`, even if one app uses it today |
| must be true with no app open | the server |
| draws, takes input or uses a platform feature | that app |
| changes the terminal, and nothing else can do it | the Ghostty fork |

### What each guide must answer

| Guide | Questions |
| --- | --- |
| Mac, Linux, phone | How do I run it and see my change? Which platform traps will catch me? |
| `cli/` | Which parts run on Linux too? What may scripts depend on? |
| `core/` | Who calls this? How do I change it without breaking an app? |
| Server, in its own repo | What must it never know about? How does an update reach the apps? |
| Ghostty | Why does each of our changes exist? How do we merge theirs? |

### Every doc, and what happens to it

| Doc | Words | Plan |
| --- | --- | --- |
| `AGENTS.md` | 3,794 | Rewrite. Its first line says ZenTerm is a native macOS terminal. Limit 1,000 *proposed*, for this file only |
| `docs/architecture.md` | 37,090 | Split and cut. Constraints the code can't show go to the part they protect. The rest goes |
| `docs/control-protocol.md` | 17,663 | Public. Keep, then trim |
| `docs/nvim-*.md` | 1,646 | Public. Keep |
| `docs/CONTRIBUTING.md` | 2,822 | Public. Cut to setup and how to send a change |
| `docs/config/`, `docs/release-notes/`, `docs/images/` | | Public. Keep where they are |
| `docs/design-system.md` | 7,800 | Shared rules go to `core/docs/`, where the theme already lives. Mac-only parts go to the Mac |
| `docs/swift-conventions.md` | 5,787 | Move to the Mac, then trim |
| `docs/releasing.md`, `docs/third-party-notices.md` | 4,240 | Move to the Mac |
| `docs/product/where-next.md` | 46 | Delete. `ROADMAP.md` replaces it |
| `docs/product/` positioning and why | 1,960 | Move to `planning/product/` |
| `docs/specs/workspaces.md`, `workspace-sessions.md`, `workspace-context.md`, and `workspace-flows.md`, not counted | 10,623 | Move to `planning/specs/`, marked on hold |
| `docs/specs/installation-adoption.md` | 1,519 | Move to `planning/specs/` |
| `docs/specs/agent-mailbox.md`, `agent-work.md` | 7,063 | Move to `planning/ideas/` |
| `docs/wip/`, two concepts | 1,284 | Move to `planning/ideas/`, with the canvas in `page-templates/` |
| `docs/specs/linux/plan.md`, `research.md`, `ghostty-spike.md` | 6,418 | What is still true goes to the Linux app's guide and docs, including the plan for each pending command, which step 7 points to. Then delete |
| `docs/specs/linux/desk-handoff.md`, `README.md` | 1,770 | Delete. Notes for a handoff that finished |
| `docs/specs/linux/headless-machine.md` | 449 | Move to `planning/specs/placing-terminals.md`. Its two bugs are still open |
| `docs/specs/house-move.md` | | Move to `planning/specs/`. Delete it once the move is done, as `AGENTS.md` says of a finished spec |
| `docs/research/` | 597 | Move to `planning/`, where research lives |
| `docs/agent-evals/` | 5,356 | Move to `planning/evals/` |
| `.claude/` and `.agents/` test auditor | 1,442 | Keep both, since two tools read them. Check that their text matches below the settings at the top, which differ on purpose |

Deleted docs stay in git history. The pull request lists every warning it drops from `docs/architecture.md`, so a maintainer can scan the list before it merges.

Before `docs/specs/linux/plan.md` is deleted, `AGENTS.md` states the rule about shared code itself, without naming Phase 2.5, and what is left of Phase 2.5 moves to a spec in `planning/`.

### Checks for the docs

These ship in the docs pull request, so the docs pass them on the first day.

| Check | Fails when |
| --- | --- |
| Size | An `AGENTS.md` passes its limit: 1,000 words at the root, 600 for a part's guide, *proposed*. Specs, ideas and reference docs have no limit |
| Names | A guide or reference doc names a file that doesn't exist. Specs, ideas, release notes and evals are exempt, since they name future or past files |
| Index | A doc isn't linked from the guide that owns it. One link to the folder covers release notes and evals |
| Place | A doc sits outside the folders listed in root `AGENTS.md`. License notices, page recipes, test fixtures and agent skills are exempt |
| Ideas | A file in `planning/ideas/` has no status, date or reason it stopped |
| No tickets | A guide or reference doc contains a ticket number |
| Copy | The rules `bin/lint` already has, now covering every guide |

No check can tell whether a doc is worth reading. Review still owns that.

## Step 7: Placement checks

- **The phone joins the ownership check.** Today it covers Mac and Linux files only. The bridge's copied rules get rows in `core/ownership.json`, and those files can't grow. The iPhone app is covered too. It once decided for itself when a message had arrived, and that caused a double message.
- **Linux parity needs a plan.** The code accepts a pending command with no reason. Pending will have to name its plan, or the core won't compile. The count can only go down, so a new Mac command ships with its Linux half or trades places with one that is pending. "Never" gets a limit too, or marking a command that way would get around the rule.
- **Features that aren't commands** can't be caught this way. The shipping steps and the pull request template ask for them.

## Step 8: How work happens

Today the process depends on a person steering it, through prompts, skills and instructions. The goal is that an agent can follow it alone.

- **Start from real sessions.** Read a set of finished ones and mark each place a person had to step in. Those are the gaps.
- **Put the process in the repo.** `AGENTS.md` sends agents to the `ship-feature` and `runbook` skills, and the repo holds neither.
- **Say where an agent must stop.** Everything outside that list, it does alone.

This gets its own plan once the rest is done.

## The end structure

Where the repo ends up once the core move and Linux parity are done. That is past step 8. Each mark says how settled a line is:

- **[D]** is decided.
- **[L]** is already written in the [Linux plan](linux/plan.md) or `core/ownership.json`.
- **[S]** is a suggestion nobody has accepted.

An unmarked line is a folder that keeps its place.

```text
apps/                       [D] Each app draws, takes input and talks to its OS. No rules
  macos/
    Sources/
      ZenTerm/              [L] Views and platform code. Its rules have moved to the core
        App/
        Features/               Same names as Linux. See the table below
        Services/           [D] Called Core today
        UI/
        Tokens/
      TerminalKit/              The only part that uses Ghostty
      PageKit/                  The only part that uses WebKit
      PaneKit/, TabKit/     [S] Gone. Both are thin layers over the core
    Tests/                  [L] Mostly views. Rule tests live in the core
    docs/
  linux/
    crates/
      zenterm-linux/src/
        app/
        features/           [D] Same names as the Mac. See the table below
        services/
        ui/
      zenterm-ghostty/          The only part that uses Ghostty
    docs/
  ios/                      [D] Shows what the bridge sends it
  android/                  [D] Same bridge
bridge/                     [S] Rewritten in Rust so it calls the core, and ships inside the desktop app. Node today
cli/                        [L] zen, rewritten in Rust. Optional, and last. The Mac app uses the Swift libraries
                                beside it, so those stay until it uses the Rust versions too
core/                       [D] Every rule, once
  crates/
    zenterm-core/               See the table below
    zenterm-server-client/  [S] One server client for the Mac, Linux, zen and the bridge. There are two today
  ZenTermCore/                  How Swift calls the core
  assets/                   [D] Page styles, page scripts and icons both desktop apps use
  docs/                     [D] Design rules both desktop apps follow
vendor/
  ghostty/                  [D] A thin fork. Both patch folders are gone
  zen-server/               [D] Runs terminals. Knows nothing about tabs, workspaces or the order of agents
docs/                           Public
planning/                   [D] Specs, ideas, research, product
bin/
```

### Feature folders

| Mac | Linux | On Linux |
| --- | --- | --- |
| `Agents`, `Machines`, `NavDrag`, `Palette`, `Panes`, `Sidebar`, `Tabs`, `ToolFloats` | `agents`, `machines`, `nav_drag`, `palette`, `panes`, `sidebar`, `tabs`, `tool_floats` | Sorted in step 4 |
| `Pages`, which gathers page code now in `App` and `Panes` **[S]** | `pages` | Sorted in step 4 |
| `Diagnostics`, `KeepAwake`, `Settings`, `TerminalModes`, `Toasts`, `Updates`, `Worktrees` | `diagnostics`, `keep_awake`, `settings`, `terminal_modes`, `toasts`, `updates`, `worktrees` | New **[L]** |
| `CursorTrail`, `Onboarding` | `cursor_trail`, `onboarding` | No plan for either. They aren't commands, so nothing tracks them **[S]** |
| `MenuBar`, `Workspaces` | None named | |

### Modules in `zenterm-core`

`core/ownership.json` says which rules each module still waits for.

| Module | State |
| --- | --- |
| `characters`, `commands`, `config`, `config_text`, `control`, `keymap`, `layout`, `naming`, `pages`, `panes`, `storage`, `tabs`, `theme`, `tokens`, `tool_float`, `xdg` | Exists |
| `agents` | New **[L]**. Which agents run, and what state each is in |
| `attention` | New **[L]**. What needs the user, and what counts as seen |
| `brands` | New **[L]**. Which icon a program gets |
| `close_stakes` | New **[L]**. What a close would stop |
| `machines` | New **[L]**. Machine states, names and menus |
| `palette` | New **[L]**. Commands, pickers and how typing ranks them |
| `sidebar` | New **[L]**. Sections, filters and folds |
| `terminals` | New **[L]**. What the app knows about each terminal |
| `workspaces` | New **[L]**. Order and stepping |

## Not part of this

- **The rest of the core move.** It picks up again after step 7. One question is open for it: does the server client go in `zenterm-core`, or in a crate of its own? The [Linux plan](linux/plan.md) puts `ServerKit` in `zenterm-core`. This spec says the core runs nothing, and its end structure suggests a separate `zenterm-server-client`.
- **Bringing `zen-server` into this repo,** renaming anything users see, and replacing Linear.

## Risks

- **A path the script misses.** Most would fail the build. A release script might not, which is why step 3 has a test release build.
- **Work that starts mid-move.** Any branch open across step 3 gets a painful merge, which is why step 1 comes first.
- **Cutting something that mattered.** `docs/architecture.md` holds real warnings. Step 6 lists every one it drops.

## Decided

- Apps are named for their OS.
- Release at the clean slate, before the move.
- `zen` lives in `cli/`.
- Agent inbox and agent work are kept as ideas.
- The workflow gets its own plan at the end.
- Specs, ideas and research live in `planning/`.
- The Mac app's `Core` folder becomes `Services`, so core means one thing.
- The Ghostty fork is step 5, after matching names and before the docs.
- New Mac features are paused until Linux has 10 or fewer commands pending. Fixes carry on, work already started finishes, and the core move picks up after step 7.
- Specs and ideas have no word limit.
- Pages live in `~/.zenterm/workspaces/<workspace>/pages/`.

The limits marked *proposed* get settled in step 6. The server client question under "Not part of this" belongs to the core move. Nothing else is open.
