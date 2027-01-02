# How we work

Tickets, pull requests, CI, specs and designs. For maintainers and the agents that work for them. Nothing here is needed to send a change from outside. [Contributing](../docs/CONTRIBUTING.md) covers that.

## Tickets

Work lives in Linear, in the **ZenTerm** workspace, on the one team **ZenTerm** (`ZEN`). Linear is private. Never ask a contributor to read a ticket, and never make a change wait for one. A pull request from outside gets a ticket made for it.

- **A ticket is the size of one pull request:** one ticket, one branch. It names the change and its done-when lines, and links to the spec for the reason. When several tickets can only merge together, each still keeps its own ticket.
- **An epic is a Linear project, never an issue.** A ticket outside an epic has no project.
- **Every ticket has a priority, a status and a kind:** `Bug`, `Feature`, `Improvement`, `Performance`, `Hygiene`, `Infra`, `Chore`, `CI`, `Release` or `Website`.
- **Name a status, label or project by its name, never its ID.** An ID breaks when a workspace moves.
- **Move a ticket to Todo and In Progress yourself.** GitHub moves it to In Review and Done.
- **Suggest a ticket only for a complex or risky finding,** and file it only when the maintainer agrees.

## Specs

- **An epic's spec is `planning/specs/<epic>.md`, never in Linear.** It holds the decisions and the tickets with their done-when lines.
- **The pull request that departs from a spec updates it.**
- **When the epic ships, move what stays true into the docs of the part it changed. Then delete the spec.**

## Pull requests

- **Take the branch name from the ticket's `gitBranchName`, as it is.** Name the ticket in the commits and the pull request.
- **Write `Closes #N` for the GitHub issue a pull request fixes.** A `ZEN-` number doesn't close one. Look with `gh issue list`.
- **Merge `main` in only when GitHub reports a conflict.** A branch may be behind.
- **Wait with `bin/wait-ci`,** from the branch's worktree. It waits for the pull request to match your commit, then for the required checks. Exit 2 means a conflict.
- **Auto-merge only when the maintainer asks for it,** for one pull request or a set. The agent that started the work reads each final report and turns it on with `gh pr merge <pr> --auto --squash --match-head-commit <sha>`. A helper never does.

## CI

- **These checks are required:** `Unit Tests`, `Integration Tests`, `Lint`, `Linux zen`, `Linux app`, `zenterm-core (Linux)`, `Bridge` and `iPhone app`. One that is skipped counts as passed.
- **`bin/ci-changes` decides which ones a change needs.** A change to docs, `apps/linux`, `apps/ios` or `bridge/` alone skips the Mac tests. A change to `docs/config/` needs them, because one reads those files. So does one to `.claude/skills/`.
- **A push to `main` that changes only docs starts no CI run.** That covers `docs/` folders, `planning/`, `AGENTS.md` files, `README.md` and `ROADMAP.md`, but not `docs/config/` or a skill. Run `bin/lint` with no files first, because nothing else checks it.
- **A flaky test gets a ticket with the `CI` label,** even when a rerun passes. Name the pull request, the run, the test and the line that failed. Comment on the test's ticket when it has one.

## Agent evals

A finding on how agents use `zen` goes in `planning/evals/YYYY-MM-DD.md`, one heading per agent, from [the template](evals/TEMPLATE.md). `bin/agent-eval` prints the Claude scorecard. When a finding changes how ZenTerm works, the docs for that part change too.

## Designs

- **Every design goes on one canvas, [ZenTerm Designs](https://claude.ai/artifact/GJiTtwXDjTu1qw9cWFoTo5),** never a separate one. It has a page per feature, and an artboard goes in a titled section of its feature's page. Read `project/canvas.json` first, and keep what is there.
- **A design is a sketch.** The shared controls and the tokens are the truth. Build from those, never copy a value off a design, and say when it asks for something they don't have.
- **A tracker, a spec page or a designs page starts from `zen page new`.** `zen guide show` says which to pick. Change its copy to what was asked for. The [design canvas template](ideas/zen-design/RECIPE.md) doesn't ship with the app.
