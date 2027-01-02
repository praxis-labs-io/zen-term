# Roadmap

Where ZenTerm stands now, what to assume while you work, and what is on hold. The change that makes a line here wrong fixes it.

## Where each part stands

| Part | State |
| --- | --- |
| Mac app | Released, and it updates itself. For now it gets fixes, and features already started |
| Linux app | Works when you build it from this repo. Nobody can install it yet. [What it lacks](apps/linux/docs/pending-commands.md) |
| iPhone app and bridge | Work when you build them. They aren't in the App Store |
| `zen` | Released with the Mac app. It runs on Linux too |
| `core/` | Holds half of the rules both desktop apps need. `core/ownership.json` says which ones are still in the apps |
| ZenTerm Server | Released inside the Mac app, which also installs it on the Linux machines you add |

## What is happening

1. **The repo is being put in order.** Each part has its folder and its guide. [The plan](planning/specs/house-move.md) has the steps.
2. **Then the rest of the shared rules move to `core/`,** in [this order](planning/specs/core-move.md).
3. **The Linux app gets the commands it lacks,** and [its first release](planning/specs/linux-release.md).

## What to assume

- **New Mac features wait** until the Linux app has 10 or fewer commands pending. Fixes carry on.
- **People have the released Mac app, with settings, layouts and servers of their own.** A change has to work with what is already on their machines.
- **Two versions meet.** An app, a `zen` and a server can each be older or newer than the others.
- **A machine can run the server with no app.** What has to be true there goes in the server.
- **The repo is public,** and so is every plan in it.

## On hold

| Work | Waits for |
| --- | --- |
| [Workspaces that outlive a session](planning/specs/workspaces.md), with [sessions](planning/specs/workspace-sessions.md), [context](planning/specs/workspace-context.md) and [flows](planning/specs/workspace-flows.md) | the repo to be in order, and an approved plan |
| [Smooth scrolling](planning/specs/smooth-scrolling.md) | new Mac features to start again. A prototype works |
| [Counting installations](planning/specs/installation-adoption.md) | new Mac features to start again. Only the spec exists |
| [Terminals on a machine with no app](planning/specs/placing-terminals.md) | somebody to take it. Two bugs are open |

[Ideas](planning/ideas) have nothing scheduled. Each one says why it stopped, or what is still open.
