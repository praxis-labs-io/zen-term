# Designs

**A note from 2026-12-24, and not scheduled.** Only the template below exists. The design pane, the compiling in the server and the separate skills were never built.

**Why it stopped:** there is no time for it now. It is still wanted.

**What would restart it:** time to work on it. The pane is a new Mac feature, and those wait until Linux has 10 or fewer commands pending.

An agentic design canvas inside ZenTerm for designing atoms, molecules, organisms, and page prototypes with React and Motion, driven by any model from the terminal.

## Core model

- **A design is plain `.tsx` or `.jsx` source.** Real state, hooks, handlers, springs, and procedural canvas code are the artifact rather than a static mock.
- **Storage stays out of a user's repo by default.** New designs live under `~/.zenterm/designs/<collection>/`, while opening a design file from any folder or repo works identically. No local database is needed until cross-collection search exists, and any future SQLite index is a rebuildable cache.
- **Canvas theme is isolated from chrome theme.** The surrounding shell uses ZenTerm's `--zen-*` variables. The canvas owns its own light and dark palette tokens (`--c-*`) toggled independently so components can be evaluated in both appearances regardless of the terminal theme.
- **Point-to-agent feedback.** Point mode outlines elements on the canvas, opens a note composer beneath a clicked target, and sends `{ design, component, theme, element, label, text, note }` through `window.zen.send` straight to the parent agent pane.

## Dedicated design pane

Instead of an open-ended browser page with an address bar, a design pane is a locked pane content kind built over `PageSurface`:

- **Native header replaces the address bar.** Left: a native component picker grouped by tier (`Atoms`, `Molecules`, `Organisms`). Right: Point, Replay, the canvas light/dark switch, and standard pane controls. No address pill, no back/forward buttons.
- **Navigation lock.** The navigation delegate permits only the served design folder on `zen-server` and cancels external navigations so a design pane never turns into a general web browser.
- **Server-side compilation.** Teaching `zen-server` to compile `.tsx` and `.jsx` on request (for example with `oxc`) removes `@babel/standalone`, avoids starting Node or Vite per design, and lets page prototypes import sibling component designs with native ES module imports over vendored React and Motion.

## Layered agent skills

Keep `zen` lean and move context-specific instructions into separate owned skills once the four agent skills come from a single generated source:

1. `zen`: panes, helpers, waiting, messaging.
2. `zen-pages`: opening, reading, evaluating, snapshotting, and `window.zen.send`.
3. `zen-design`: design file conventions, states and props, motion springs, and handling Point payloads.
4. `<repo>/.agents/skills/design`: optional repo-owned tokens and component rules when working inside an app's repository.

## The template

[`zen-design/`](zen-design/RECIPE.md) holds the canvas: the component picker, Point, Replay and the light and dark switch, with
three example components. Start a design from it with:

```sh
cp -R planning/ideas/zen-design <folder>
zen pane open <folder>/index.html --split right
```

Copy it into a folder that does not exist yet, beside the pages `zen page list` prints, so a clean build does not delete
it. Edit the copy, and keep one page per piece of work. Change the canvas here only for a change every later page should
get.

The first session's voice composer is on the `spec/zen-sketch` branch, in `specs/zen-sketch/components.jsx`.

## Open questions

- How states and editable props layer onto a single-component canvas without turning it into Storybook chrome (for example, card-level popovers that send saved prop edits back through `window.zen.send`).
- Pinning and bundling vendored ES modules (React, Motion, icon sets) offline vs. allowing opt-in import map entries.
- When a user wants to design against an existing TypeScript repo's components, how an opt-in local Vite bridge plugs into the same design pane header contract.
