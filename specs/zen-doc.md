# zen-doc

Agents write HTML pages into web panes: ticket trackers, charts, flows, design options, specs. Each page today brings
its own CSS and palette. The three trackers open on 14 Dec carried 3 to 9 KB of hand-written CSS and 11 to 28
hardcoded colors each, and two of the three broke on a light theme. zen-doc makes the tracker a file the app renders,
as it renders Markdown, and gives every other agent page a kit built on the theme.

The working prototype is in `specs/zen-doc/`. Open `specs/zen-doc/tracker.html` in a web pane: it renders
`tracker/data.json` the way the app will render a tracker file. `specs/zen-doc/wrapup.html` does the same for a wrap-up. `kit/theme.css` stands in for the variables the app
passes.

The prototype reads `updated`, `summary` and each wave's `state` from its JSON. It has no derived values beyond the
counts, no checks on the data and no live helper states.

## Decisions

- **A page about the work takes the theme. The work itself never does.** A tracker, a status board, a chart of the
  work, a flow and a spec are reports, so they take the theme. A website, a landing page, a product prototype or a dev
  server is the work, so it keeps its own brand. A design comparison is a report around the work: the frame takes the
  kit, and each option renders in its own styles inside an iframe.
- **Theming is opt-in.** A served page gets the `--zen-*` variables only when it declares
  `<meta name="zen-theme" content="...">`, as ZEN-1270 specifies. A page that doesn't declare it gets nothing, so a
  dev server or a design can never pick up the theme.
- **The tracker is a file the app renders.** A file named `*.tracker.json` opened in a web pane renders as a
  tracker, as a `.md` file renders as Markdown: the app owns the renderer and its stylesheet, and the agent writes only
  data. The suffix shows in the pane header and needs no sniffing of the JSON. A write to the file updates the pane.
  Trackers were 6 of the 9 agent pages surveyed, and one data model carried both ZenTerm's and Craftwork's plans.
- **The wrap-up is a file the app renders too.** `*.wrapup.json` is the summary and postmortem of a finished batch of
  work. It has its own file and layout, because a tracker shows state now and a wrap-up compares the result with the
  plan.
- **The renderer is web, not AppKit.** It runs in the web pane, in a content world of its own, like the Markdown
  renderer, and takes the theme the same way. A layout change ships in the app's resources, not in Swift. AppKit is
  the next step only if the web tracker can't match the chrome's row behavior.
- **Every other agent page uses the kit.** Dashboards, charts, design comparisons and one-off views vary too much for
  a fixed format. The kit ships in the app's resources and is served at a reserved path on every served folder: one
  copy, versioned with the app, instead of one per vendored skill. The skill gives examples, not shells.
- **The kit reads only `--zen-*` variables.** No literal color, font, size, radius or duration. Each component's
  classes carry its own prefix, unique across the kit, so two components never style each other's parts.
- **The kit's console lint warns on any literal color or font** in a page's own styles. The zen skill already tells
  an agent to read `zen pane console` after each change.
- **Specs stay Markdown.** A spec is `specs/<epic>.md`, which renders in the theme. Diagrams are mermaid blocks
  (ZEN-1271). The skill steers an agent away from writing a spec as HTML.

## Variables the renderers need

`MarkdownPage.theme` gives ink, fills, structural alphas, accent, the ANSI colors, fonts, type sizes, weights,
spacing, radii and the border width, to the Markdown renderer and, with ZEN-1270, to served pages. The tracker and
the kit also need these, derived from the chrome's own tokens:

| Variable | From |
| --- | --- |
| `--zen-positive`, `--zen-warning`, `--zen-destructive`, `--zen-info` | `ChromeTheme`'s state roles |
| `--zen-working`, `--zen-done`, `--zen-blocked` | The agent state roles, so a helper's dot matches its Agents row |
| `--zen-raised-float` | `chrome.raised(.float)` |
| `--zen-tint-alpha` | `ChromeTheme.badgeTint` |
| `--zen-ease-out`, `--zen-duration-press`, `--zen-duration-ease`, `--zen-duration-slide` | `Motion` |

The prototype stubs them in `kit/theme.css`.

## Tracker

The tracker renders an agent's plan for an epic: waves of tickets, the helpers working them, what blocks what, and
what needs the person.

### Data

The file is one JSON object.

| Field | Holds |
| --- | --- |
| `title`, `summary?` | The header. `summary` is one line under the progress bar, derived when absent. |
| `refs[]` | `{label, value}` pairs in the eyebrow: the Linear project, `origin/main`'s commit. |
| `needsYou` | `{title?, items[], after?}`. What the person has to do, first on the page. |
| `waves[]` | `{title, state?, role?, meta?, goal?, items[]}`. `state` is derived when absent. A wave whose tickets are all done folds. |
| `waves[].items[]` | A ticket, below. |
| `decisions[]` | `{id?, text}`. Locked decisions, folded. |
| `gates` | `{title?, items[]}` of `{id, label, state?}`. Success gates, as dots. |
| `closed` | `{done?, other?, items[]?}`. Counts and optional rows for closed work, folded. |

A ticket is `{id, title, state}` plus any of: `url`, `label`, `pr {n, url?, ci?}`, `helper {name, pane?, state,
word?}`, `priority`, `size`, `kind`, `repo`, `blockedBy[]`, `blocks[]`, `needsYou`, `note`, `details[]`. `state` is
one of `queued`, `ready`, `waiting`, `working`, `review`, `ship`, `blocked`, `design`, `done`, `canceled`. `ci` is one
of `green`, `red`, `running`, `merged`, `approved`. `label` replaces the state word, as in "Stopped by You". Text in
`note`, `details` and `goal` takes backticks for code.

### Derived values

An agent writes a fact once. The app works out the rest on every draw.

| Value | From |
| --- | --- |
| The counts, the bar and the filters | The tickets' states and `closed` |
| The updated time | The file's modification time. The file has no field for it. |
| `summary`, when absent | The PRs open, the PRs with failed CI and the helpers working, leaving out zeros |
| A wave's `state`, when absent | Done when every ticket is done or canceled. In Progress when one is in flight. Blocked when none is in flight and one is blocked. Otherwise none. |

A written `summary` or wave `state` replaces the derived one.

### Checks

Each draw checks the file and lists what it finds in `zen pane console` as warnings that name the ticket. The tracker
still renders.

- A `state`, `ci` or helper `state` outside its list. A ticket with an unknown `state` shows Unknown State in the
  warning role and counts as Queued, so it never drops out of the counts.
- Two tickets with one ID.
- A ticket waiting on one the file marks done.
- A ticket whose PR is merged but whose `state` is not `done`.

A `blockedBy` ID that is not in the file is not a warning, because a ticket can wait on one in another epic.

### Live helper states

A ticket names its helper. The app looks the name up among the helpers of the pane that opened the tracker, because a
helper's name is unique only there. While the helper runs, its state in the Agents list replaces the one in the file
and the row changes with no write. When no helper matches, the file's state stands.

A PR's CI state and merge come from the file. Reading them live needs GitHub access, which is ticket 6.

### Layout

- **Header.** The refs and the updated time, the title, the counts, a progress bar, the summary, and a
  segmented filter: All, Needs You, In Flight, Waiting, Design, each with its count. The header sticks as a
  translucent layer. A fade at its lower edge shows once the page scrolls.
- **Counts.** Done, In Flight, Waiting, Design and Queued, each a number in its state's color over a label. Waiting
  holds blocked and waiting tickets, as its filter does, and is red only when one is blocked. A zero is faint. Done
  includes closed work.
- **Needs You.** A tinted block with numbered items, in the `done` role, the color of an agent waiting on the person.
- **A wave.** A heading with its state word and a done count, a one-line goal, then its tickets as rows in one rounded
  group.
- **A ticket row.** Two lines at rest. The title, then the ID and one status on the left, with High priority and the
  PR number at the right edge. The dot takes the status's color. The status is the first that applies: CI Failed,
  Helper Blocked, the ticket's `label`, "Waits on ZEN-1323", the PR's CI state while the ticket is in flight or in
  review, else the state word. A queued, ready or done ticket shows none. The note, details, priority with size and
  kind, the helper and its pane, the repo, and Unblocks open behind a chevron.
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
| Title and counts, counts and progress, progress and summary, summary and filter | `space-16`, `space-12`, `space-4`, `space-16` |

### Behavior

- **No entrance motion.** The tracker redraws on every data write, so an entrance would replay each time.
- **The page stops at its edges.** It does not bounce when scrolled past the top or bottom.
- **The page shows no scroll bar.** A part that scrolls inside the page, such as a wide table, shows a thin one.
- **The filter answers on pointer-down.** Its selection slides on `--zen-ease-out`. Left and Right move it.
- **A row opens on click, Return or Space.** Its chevron turns, and its detail opens by row height.
- **State survives a write.** The filter, the open rows and the folded sections stay as they were when the file
  changes.
- **A file that doesn't parse** shows the parser's error and its line in the pane and in `zen pane console`, with
  the last good render kept below it.
- **`zen pane read`** returns the rendered tracker as text, so an agent can check what it wrote.
- **Reduced motion** drops the slide and the height change. **Reduced transparency** makes the header solid.

## Wrap-up

The wrap-up answers, in order: was the work done, what does the person do next, did it meet its goals, where did the
time go, and what is left. Each section fits a glance, and its detail opens on click.

### Data

The file is one JSON object.

| Field | Holds |
| --- | --- |
| `title`, `eyebrow`, `stamp?`, `verdict` | The header. `verdict` is two sentences at most: the result against the plan, and the one finding worth remembering. |
| `counts[]` | `{label, value, state?}`: Done, Deferred, Dropped, Loose Ends. |
| `next[]` | What the person has to do, most urgent first. |
| `goals[]` | `{name, was, now, goal, verdict}`. `verdict` is `met`, `partly` or `missed`. |
| `timeline` | `{prs[], label[]?, foot?}`. A PR is `{id, title, open, green, merged}`, with GitHub's ISO times. `label` names the PRs worth marking. |
| `lessons[]` | `{title, cost, what, change}`. `change` is what to do next time. |
| `open[]` | `{title, kind, why, id?, state?}`. Everything deferred or dropped, and each loose end. |
| `shipped[]` | `{title, prs[]}`, grouped by result, not by ticket. |

### Where time went

A bar per PR, from open to merged, splits into time in CI and time green and waiting to merge. The app adds up both
from the timestamps. In the batch the prototype shows, PRs waited 7 h 43 min and spent 3 h 19 min in CI. The median
wait was 16 minutes before the person said to merge at will, and under 1 minute after.

The totals add PRs that overlap, so the chart says "All PRs together". They are not time the session could get back.

### Rules the skill gives

- A goal comes from the ticket's done-when line, with its number. A goal with no number is left out, not estimated.
- Every number is read from GitHub, Linear or git when the wrap-up is written, not from the session's chat or tracker.
- A number counts this batch only. A total that other work moved is measured at the batch's own commits.
- Everything not done has a reason. A problem met on the way with no ticket is a loose end.
- A goal met in part says `partly`, even when its ticket is Done.
- A merge the person's running build does not have is in `next`.

## Enforcement

| Layer | Stops |
| --- | --- |
| The app renders trackers | Drift on the most common page: an agent can't style a tracker at all |
| Opt-in theme meta | A dev server, site or design picking up the theme |
| The kit's console lint | Literal colors and fonts on a kit page |
| The skill's scope rule | An agent theming the work itself |
| Skill evals | The skill text drifting: "design a landing page for my bakery" writes no `zen-theme` meta; "track the Web Panes epic" writes a `.tracker.json` |

## Tickets

1. **Give the renderers the state and motion variables.** zen-term, S.
   - The Markdown renderer's theme, and a served page's under ZEN-1270, carry every variable in the table above,
     from the chrome's tokens, light and dark.
   - A theme change sets them again with no reload.
2. **A web pane renders a `.tracker.json` file as a tracker.** zen-term, M. Blocked by 1.
   - `zen pane open plan.tracker.json` shows the tracker in the theme, with the layout, spacing and behavior above,
     on this Mac and from another machine.
   - A write to the file redraws it with the filter, open rows and folds kept.
   - A file that doesn't parse shows the error and its line, lists it in `zen pane console`, and keeps the last good
     render.
   - `zen pane read` returns the rendered text. The header shows the file's chip.
   - A file with no `summary` or wave `state` shows the derived ones, and the updated time is the file's.
   - Each check above prints one warning naming the ticket, and the tracker still renders.
3. **Ship the kit for served pages.** zen-term, M. Blocked by 1 and ZEN-1270.
   - A served page that declares `<meta name="zen-theme" content="doc">` and links the kit renders its components in
     the theme, from the reserved path.
   - The lint warns in `zen pane console` on a literal color or font in the page's own styles, and never on the kit's.
   - The Markdown stylesheet and the tracker build on the kit's base, so they never drift.
4. **The zen-doc skill.** All four `Sources/AgentSetup/*/SKILL.md`. S. Blocked by 2 and 3.
   - It names the report-or-work rule first, then the tracker file, the kit for everything else, and the console
     check.
   - Evals: a design request writes no `zen-theme` meta; a tracker request writes a `.tracker.json`; a kit page has no
     literal colors.
5. **A tracker row follows its helper's live state.** zen-term, S. Blocked by 2.
   - A helper that blocks, stops or exits changes its row with no write to the file.
   - A name that matches no helper of the opening pane leaves the file's state in place.
6. **A tracker row follows its PR's live CI and merge.** Later, not sized. Blocked by 2.
   - Decide first how the app reads GitHub: the `gh` login on the machine, or a sign-in of its own.
7. **A web pane renders a `.wrapup.json` file as a wrap-up.** zen-term, M. Blocked by 2.
   - `zen pane open batch.wrapup.json` shows the sections above in the theme, with the detail closed.
   - The timeline's totals come from the timestamps, in this Mac's time zone, for a batch of an hour or of a week.
   - Hovering a bar, or focusing it with the keyboard, shows its PR and both times.
   - The skill gives the rules above. Eval: "summarize this batch with a postmortem" writes a `.wrapup.json` with a
     reason on every item not done.
