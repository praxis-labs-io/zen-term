# Pages

**Partly shipped. The rest isn't scheduled, as of 2027-01-01.** The note dates from 2026-12-24. Since then `zen page new` starts a page from a template, and `zen page list` shows the ones a workspace keeps in `~/.zenterm`. Saving a page for any agent to use again in another repo was never built.

**Why it stopped:** the rest is planned in the [workspaces spec](../specs/workspaces.md), where a person saves a page as a template and uses it in any workspace.

**What would restart it:** that spec, which is on hold. The idea rests on the first open question, whether a different agent can use a saved page well. That is untested, so test it before you build.

Your agents build the views you work from, and you keep the ones you like.

Agents already write HTML pages into web panes: trackers, wrap-ups, charts, flows. Each one starts from nothing, so
each brings its own look, and it is lost when the work ends. The idea is that a person shapes a page by talking to an
agent, saves it, and any agent can use it again in another repo.

## How it feels

1. "Show me this epic as a board." The agent builds a page in the theme.
2. "Less dense. Put blockers on top." They shape it together.
3. "Keep this as my tracker." The agent saves it.
4. Later, in another repo with another agent: "Track this with my tracker."

## The idea

- **The person's page is the format.** ZenTerm does not define what a tracker is. It gives pages the theme, a folder to
  live in, and two starters to use or change.
- **A saved page is a folder of plain files,** such as `~/.config/zen-term/pages/tracker/`. Any agent can find, read,
  change and save one with the tools it already has.
- **Every page carries a recipe.** It says what the page is for, where its facts come from, and the rules for filling
  it in. The layout alone does not stop an agent writing a bad summary.
- **Using a page copies it.** Work in progress never changes the saved one.
- **A page about the work takes the theme. The work itself never does.** A tracker takes it. A website design keeps its
  own brand.
- **The app's own interface stays as designed.** People shape what goes in a web pane, not the chrome around it.

```
pages/
├── AGENTS.md          how to use, change and save a page
└── tracker/
    ├── RECIPE.md      its purpose, facts, fields, rules and look
    ├── index.html     the layout, in the theme
    └── data.json      an example, replaced in each copy
```

## What ZenTerm would add

- The folder of saved pages and its `AGENTS.md`.
- A few lines in the zen skill: look for a saved page first, save one only when asked, keep the theme off the work
  itself.

The app already gives a page opened from a file the theme, and `zen page new` already copies a starter.

## The starters

Each opens in a web pane and has a recipe. They ship with the app, in `cli/Sources/AgentSetup/Pages`, and
`zen page new <template> <name>` copies one into the workspace's kept pages. `zen guide show` tells an agent which to
pick from what the person asked for, and that the copy is theirs to change.

- **Tracker.** The live state of a piece of work: counts, what needs the person, and items in groups with one status
  each. The work can come from an issue tracker, a Markdown list or the conversation. A Spec or a Designs tab appears
  only when the person asks for one.
- **Spec.** One Markdown document with contents, callouts and diagrams.
- **Designs.** Finished designs, at a glance and one at a time with notes.
- **Blank.** An empty page in the theme, with the shared parts and a recipe that lists them, for a page none of the
  others fits.
- **Wrap-up.** The postmortem of a finished batch: goals against results, where the time went, what was not done and
  why. It is a layout in the kit with no template of its own.

They share `Pages/kit`, which the command copies into each page. `kit/theme.css` stands in for the theme outside
ZenTerm.

## Why here

herdr's desktop app lets people reshape the whole app by asking an agent: plain files, an `AGENTS.md` beside them, and
a gallery of what others made. Its mods can't show web pages, and people ask for that. ZenTerm's web panes already can,
so the same idea fits pages, without making the app itself editable.

## What it gives up

- A page shows what the agent last wrote. The app does not check its data or add live helper and CI states.
- Two people's trackers will not look alike.

## Open questions

- **Can a different agent use a saved page well?** The idea rests on this, and it is untested. The test: give a new
  agent the wrap-up, another batch of work, and one sentence. Its numbers should match GitHub, and the layout should
  not change.
- Should pages follow a person between machines?
- A page from someone else runs code. What should happen before it opens?
