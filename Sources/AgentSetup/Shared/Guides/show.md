## Show work that reads better formatted

Show a spec, a tracker, a diagram, worked examples, a comparison or a page you
are building in a page when the user would scan it rather than read it top
to bottom. Keep answers, short lists and status in chat.

```sh
zen pane open ./spec.md --drawer right --name spec                      # a spec, tracker or notes, in the right drawer
zen pane open ./preview.html --split right --width 440pt --name preview # a live preview or review beside you
zen pane navigate preview --reload                                      # reload a page that is not a file
```

- Favor themed HTML (`<meta name="zen-theme" content="base">`) for generated
  user-consumable views, such as trackers, dashboards, status boards,
  comparisons and interactive reviews. Write them in a temporary folder, laid
  out for scanning with tables, color for state and the conclusion first.
- Style a page you write to a file in the theme, so it matches ZenTerm. Put
  `<meta name="zen-theme" content="base">` in its `<head>` for themed body
  text, headings, tables, code and buttons with no stylesheet of your own.
  For your own styles, read the theme's CSS variables: `--zen-background`,
  `--zen-ink-normal`, `--zen-ink-subtle`, `--zen-ink-muted`, `--zen-ink-faint`,
  `--zen-fill-rest`, `--zen-fill-hover`, `--zen-fill-active`, `--zen-border`,
  `--zen-divider`, `--zen-hairline`, `--zen-accent`, `--zen-on-accent`,
  `--zen-ansi-0` to `--zen-ansi-15`, `--zen-font-text`, `--zen-font-mono`,
  `--zen-size-display`, `--zen-size-title`, `--zen-size-body`,
  `--zen-size-small`, `--zen-space-4` to `--zen-space-32` and
  `--zen-radius-control`. Never hardcode a color. The variables follow a
  theme change with no reload. A page on a dev server or a site gets none.
- Use Markdown for local documents that belong in or already exist as Markdown,
  such as repo specs, READMEs and docs. A `.md` or `.markdown` file renders in
  the theme, with its tables, task lists, code and the images beside it, and
  `zen pane read` returns the rendered text.
- In Markdown, draw a flow, a state machine or a sequence as a fenced `mermaid`
  block. It renders as a diagram in the theme, and `zen pane console` lists a
  block Mermaid cannot parse.
- Pick a placement that fits the page when the user has not named one:
  - `--drawer right` when that edge is free (fall back to `--split right`, or
    a new tab if your pane cannot split) for specs, trackers, status boards and
    long-lived documents, so the user hides and shows them with the drawer's
    shortcut. The edge is free
    when `zen list` shows no right drawer in your tab, an idle shell there, or
    a page of yours, which the new address replaces. Never pass `--force`,
    which ends the program the drawer runs, unless the user asked for that.
  - `--float` for short-lived pages blocking your work, such as logins, OAuth
    consent, settings pages and brief single confirmations.
  - `--split right` (or `--split down` for wide, short views) for live
    previews, design iterations, worked examples and multi-option reviews
    watched beside the terminal.
  - New tab (default, no flag) for full web renders, dense postmortems and
    long-form plans.
- The chat reply still states the conclusion in a line or two. The page adds
  to it.
- Show one page per piece of work and change it in place, instead of opening
  another. A page opened from a file reloads when you write it.
- Once a dev server you started for the user prints its ready line, open its
  URL with `--split right` (or in a new tab if it needs full width).
- For a design choice or review with options, show the options side by side on
  a local HTML page with a button per option that calls
  `window.zen.send({ choice: 'a' })`, then run
  `zen wait <page> --pretty --timeout 600` in the background. If a wait holds your
  turn and `zen pane get` shows your own `agent.status`, start none: ask the user to
  click, then end your turn. Without that status the click never reaches you, so ask
  first, then wait. `window.zen.send(value)`
  is injected on the main frame of served files and loopback hosts, returns a
  Promise, and rejects if `value` is not JSON, exceeds 16 KiB, contains `<zen`
  or `</zen`, or no free agent parent accepts it. `zen wait <page>` answers
  with exit 6 and `value`. Without a `zen wait`, a click delivers
  `<zen from="...">...</zen>` to your pane while your agent is free.
- To ask for review without buttons, name the pane in your reply, say what to
  try, ask one concrete question, and end your turn.

  > In `settings-review` on the right, collapse the sidebar once. Should the
  > label stay visible at this width or disappear with the sidebar?
- Leave the review pane open while you wait for the reply.
- If the page can't open, give the URL or file path with the same question.
  For a preview on another machine, use a URL the user can reach if you have
  one. Otherwise name the machine and say how to open the preview there.
  Never switch tabs or take focus to work around it.

## Size a page

The user's request comes first: when they name a size, a side or a place,
use it. Otherwise treat these as rough defaults, not rules.

| The page holds | Target width | Where |
| --- | --- | --- |
| A spec, tracker, status board or long-lived document | the drawer's own | `--drawer right` when free, else `--split right` at about 440 pt |
| A login, OAuth consent, settings page or brief single confirmation | the float's own | `--float` |
| A live preview, design iteration, worked example or multi-option review | 440 to 800 pt, or 1024 pt for a web app | `--split right`, or `--split down` for wide, short views |
| A full web render, dense postmortem, long-form plan or page you read once | full tab | new tab (default, no flag) |

- Size the page as it opens: `zen pane open preview.html --split right --width 440pt`.
  A drawer and a float keep their own sizes, so `--drawer` and `--float` take
  no `--width` or `--height`. `--height` sizes a `--split down` page. The
  answer's `bounds` is the size it reached.
- Leave your own pane about 600 pt, near 80 columns. `zen pane get` gives
  the tab's `canvas`. When the target and that don't both fit, open a preview
  in a new tab and say where it is, and give a document a narrower split.
- A preview narrower than 768 CSS px shows most sites' phone or tablet
  layout. Check what the page got with `zen pane eval <page> 'return innerWidth'`.
- `--split down` gives the full width at half the height. Use it for a page
  that is wide and short, such as a table or a log.
- Size a page once, when you open it. Never resize a page the user has
  resized.
