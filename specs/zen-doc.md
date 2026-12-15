# zen-doc

Agents write HTML pages into web panes: ticket trackers, charts, flows, design options, specs. Each page today brings
its own CSS and palette. The three trackers open on 14 Dec carried 3 to 9 KB of hand-written CSS and 11 to 28
hardcoded colors each, and two of the three broke on a light theme. zen-doc gives an agent a kit and data-only
shells, so a page an agent writes about its work matches the chrome, follows the theme, and costs a JSON edit to
update.

The working prototype is in `specs/zen-doc/`. Open `specs/zen-doc/tracker.html` in a web pane. `kit/theme.css`
stands in for the variables ZEN-1270 injects.

## Decisions

- **A page about the work takes the theme. The work itself never does.** A tracker, a status board, a chart of the
  work, a flow and a spec are reports, so they use the kit. A website, a landing page, a product prototype or a dev
  server is the work, so it keeps its own brand. A design comparison is a report around the work: the frame takes the
  kit, and each option renders in its own styles inside an iframe.
- **Theming is opt-in.** A served page gets the `--zen-*` variables only when it declares
  `<meta name="zen-theme" content="...">`, as ZEN-1270 specifies. A page that doesn't declare it gets nothing, so a
  dev server or a design can never pick up the theme.
- **The kit ships in the app's resources.** `zen-kit.css` and `zen-kit.js` are served at a reserved path on every
  served folder. One copy, versioned with the app, instead of one per vendored skill.
- **The kit reads only `--zen-*` variables.** No literal color, font, size, radius or duration. The kit's own classes
  start with `zd-` (shared) or `zv-` (tracker).
- **A shell takes data only.** A shell is a short `index.html` that names the shell, and a `data.json` beside it.
  An agent edits only the JSON. A served page reloads when a file it fetched changes, so each update is one write.
- **A page with no shell builds from kit classes and variables.** The kit's console lint warns on any literal color
  or font, and the zen skill already tells an agent to read `zen pane console` after each change.
- **Specs stay Markdown.** A spec is `specs/<epic>.md`, which renders in the theme. Diagrams are mermaid blocks
  (ZEN-1271). The skill steers an agent away from writing a spec as HTML.

## Variables the kit needs

`MarkdownPage.theme` gives ink, fills, structural alphas, accent, the ANSI colors, fonts, type sizes, weights,
spacing, radii and the border width. The kit also needs these, derived from the chrome's own tokens:

| Variable | From |
| --- | --- |
| `--zen-positive`, `--zen-warning`, `--zen-destructive`, `--zen-info` | `ChromeTheme`'s state roles |
| `--zen-working`, `--zen-done`, `--zen-blocked` | The agent state roles, so a helper's dot matches its Agents row |
| `--zen-raised-float` | `chrome.raised(.float)` |
| `--zen-tint-alpha` | `ChromeTheme.badgeTint` |
| `--zen-ease-out`, `--zen-duration-press`, `--zen-duration-ease`, `--zen-duration-slide` | `Motion` |

The prototype stubs them in `kit/theme.css`.

## Tracker shell

The tracker renders an agent's plan for an epic: waves of tickets, the helpers working them, what blocks what, and
what needs the person.

### Data

| Field | Holds |
| --- | --- |
| `title`, `updated`, `summary` | The header. `summary` is one line under the progress bar. |
| `refs[]` | `{label, value}` pairs in the eyebrow: the Linear project, `origin/main`'s commit. |
| `needsYou` | `{title?, items[], after?}`. What the person has to do, first on the page. |
| `waves[]` | `{title, state?, role?, meta?, goal?, items[]}`. A wave whose tickets are all done folds. |
| `waves[].items[]` | A ticket, below. |
| `decisions[]` | `{id?, text}`. Locked decisions, folded. |
| `gates` | `{title?, items[]}` of `{id, label, state?}`. Success gates, as dots. |
| `closed` | `{done?, other?, items[]?}`. Counts and optional rows for closed work, folded. |

A ticket is `{id, title, state}` plus any of: `url`, `label`, `pr {n, url?, ci?}`, `helper {name, pane?, state,
word?}`, `priority`, `size`, `kind`, `repo`, `blockedBy[]`, `blocks[]`, `needsYou`, `note`, `details[]`. `state` is
one of `queued`, `ready`, `waiting`, `working`, `review`, `ship`, `blocked`, `design`, `done`, `canceled`. `ci` is one
of `green`, `red`, `running`, `merged`, `approved`. `label` replaces the state word, as in "Stopped by You". Text in
`note`, `details` and `goal` takes backticks for code.

### Layout

- **Header.** The refs and the updated time, the title, a progress bar with the done count, the summary, and a
  segmented filter: All, Needs You, In Flight, Blocked, Design, each with its count. The header sticks as a
  translucent layer. A fade at its lower edge shows once the page scrolls.
- **Needs You.** A tinted block with numbered items, in the `done` role, the color of an agent waiting on the person.
- **A wave.** A heading with its state word and a done count, a one-line goal, then its tickets as rows in one rounded
  group.
- **A ticket row.** Two lines at rest. The title, then the ID, the state word in its role's color, the PR with its CI
  state, the helper's dot and name, High priority, and the repo. A blocked or waiting ticket's state reads "Waits on
  ZEN-1323". The note, details, priority with size and kind, the helper's pane, and Unblocks open behind a chevron.
- **Gates, locked decisions and closed work** come after the waves. Decisions and closed work fold.

### Spacing

Space inside a group is always smaller than space between groups.

| Between | Space |
| --- | --- |
| Sections: Needs You, each wave, gates, the folds | `space-32` |
| The header and the first section | `space-20` |
| Two folded sections in a row | `space-12` |
| A wave's heading and its goal | `space-4` |
| A goal and its rows | `space-10` |
| A heading and its rows, with no goal | `space-8` |
| Title and progress, progress and summary, summary and filter | `space-12`, `space-4`, `space-16` |

### Behavior

- **No entrance motion.** The page reloads on every data write, so an entrance would replay each time.
- **The filter answers on pointer-down.** Its selection slides on `--zen-ease-out`. Left and Right move it.
- **A row opens on click, Return or Space.** Its chevron turns, and its detail opens by row height.
- **State survives a reload.** The filter, the open rows and the folded sections are kept in `sessionStorage` per page.
- **Reduced motion** drops the slide and the height change. **Reduced transparency** makes the header solid.

## Enforcement

| Layer | Stops |
| --- | --- |
| Opt-in theme meta | A dev server, site or design picking up the theme |
| Shells that take data only | Drift on the common pages |
| The kit's console lint | Literal colors and fonts on a page with no shell |
| The skill's scope rule | An agent theming the work itself |
| Skill evals | The skill text drifting: "design a landing page for my bakery" writes no `zen-theme` meta; "track the Web Panes epic" uses the tracker shell |

## Tickets

1. **Give served pages the kit's variables.** Extends ZEN-1270. zen-term, S.
   - A themed page reads every variable in the table above, from the chrome's tokens, light and dark.
   - A theme change sets them again with no reload.
2. **Ship the kit in the app's resources.** zen-term, M. Blocked by 1.
   - A served page that declares `<meta name="zen-theme" content="doc">` and links the kit renders its `zd-`
     components in the theme, from the reserved path, on this Mac and on another machine.
   - The lint warns in `zen pane console` on a literal color or font in the page's own styles, and never on the kit's.
   - The Markdown stylesheet builds on the kit's base, so the two never drift.
3. **The tracker shell and `zen doc new`.** zen-term and zen-server, M. Blocked by 2.
   - `zen doc new tracker <folder>` writes the shell's `index.html` and a `data.json` an agent fills in.
   - The tracker renders the data model above. A write to `data.json` reloads it with the filter, open rows and folds
     kept.
   - The shell refuses `data.json` that doesn't parse with a message in the page and the console.
4. **The zen-doc skill.** All four `Sources/AgentSetup/*/SKILL.md`. S. Blocked by 3.
   - It names the report-or-work rule first, the shells, the variables, and the console check.
   - Evals: a design request writes no `zen-theme` meta; a tracker request uses the shell; a page with no shell has
     no literal colors.
5. **The dashboard and comparison shells.** zen-term, M. Blocked by 3.
   - Built to the tracker's layout rules. Designs come first, on the canvas.
