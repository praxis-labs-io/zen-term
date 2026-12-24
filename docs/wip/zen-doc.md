# Pages

**A concept, not a plan. Nothing here is scheduled.**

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

- The theme on pages opened from a file, which is ZEN-1270, plus the state colors the starters use.
- The folder, its `AGENTS.md` and the two starters.
- A few lines in the zen skill: look for a saved page first, save one only when asked, keep the theme off the work
  itself.

## The starters

Both open in a web pane. Each has a recipe.

- **Tracker.** The live state of an epic: counts, what needs the person, and tickets in waves with one status each.
  A working version is in `page-templates/tracker/`, with Spec and Designs tabs added.
- **Wrap-up.** The postmortem of a finished batch: goals against results, where the time went, what was not done and
  why. Its prototype and recipe are on the `spec/zen-doc` branch only, in `specs/zen-doc/`.

They share `page-templates/kit/`, which `page-templates/new` copies into each page. `kit/theme.css` stands in for the
theme.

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
- How do the starters reach the folder, when a fresh install writes nothing there? `zen setup` is one way.
- Should pages follow a person between machines?
- A page from someone else runs code. What should happen before it opens?
