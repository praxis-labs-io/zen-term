# Blank

An empty page in ZenTerm's theme, with the shared parts beside it. Use it when the user describes a page that is not a
tracker, a spec or a set of designs: a dashboard, a comparison, a timeline, a report, a checklist or something of
their own. Build what they describe.

```sh
zen pane open <folder>/index.html --split right --name <name>
```

`zen guide show` says where each kind of page opens.

## What to edit

- Keep `body { padding: 0; }`. The existing `<main class="zd-page zd-stack">` sets the page padding and the gaps
  between sections. Put sections inside it without another padded wrapper.
- `index.html` is the page. Replace the title and the line under it, and build inside `<main>`.
- The `<style>` in `index.html` is for the page's own rules.
- Add files beside it as the page needs them. `fetch('data.json', { cache: 'no-store' })` keeps facts apart from
  layout, so a later update is one small edit.
- The page reloads when you save a file.

## The theme

`kit/theme.css` stands in for ZenTerm's theme, and in ZenTerm the user's own theme replaces it, with no reload when it
changes. Read these variables. Never write a color, a font or a size by hand.

| For | Variables |
| --- | --- |
| text | `--zen-ink-normal`, `--zen-ink-subtle`, `--zen-ink-muted`, `--zen-ink-faint` |
| surfaces | `--zen-background`, `--zen-fill-rest`, `--zen-fill-hover`, `--zen-fill-active`, `--zen-raised-float` |
| lines | `--zen-hairline`, `--zen-border`, `--zen-divider`, `--zen-border-width` |
| state | `--zen-positive`, `--zen-warning`, `--zen-destructive`, `--zen-info`, `--zen-working`, `--zen-done`, `--zen-blocked`, `--zen-accent` |
| other hues | `--zen-ansi-0` to `--zen-ansi-15` |
| type | `--zen-font-text`, `--zen-font-mono`, `--zen-size-display`, `--zen-size-title`, `--zen-size-body`, `--zen-size-small`, `--zen-size-caption`, `--zen-weight-regular`, `--zen-weight-medium`, `--zen-weight-semibold` |
| space and shape | `--zen-space-2` to `--zen-space-32`, `--zen-radius-control`, `--zen-radius-surface` |
| motion | `--zen-duration-press`, `--zen-duration-ease`, `--zen-duration-slide`, `--zen-ease-out` |

`kit/zen-kit.js` warns in the page's console about a rule that sets a color or a font by hand. Read it with
`zen pane console <page>`.

## The parts

Classes from `kit/zen-kit.css`. Use the ones that fit and write your own for the rest.

| Class | Makes |
| --- | --- |
| `zd-page`, `zd-stack` | the page's width and padding, and a column with even gaps |
| `zd-header`, `zd-eyebrow`, `zd-title`, `zd-lede` | a header: a small line, the title and one sentence |
| `zd-caption` | a small heading over a section |
| `zd-card` | a raised box |
| `zd-stats`, `zd-stat` with `zd-label`, `zd-value`, `zd-delta` | a row of large numbers |
| `zd-table`, with `zd-n` on a numeric cell | a table |
| `zd-rows`, `zd-row` with `zd-id`, `zd-text`, `zd-note` | a list of rows with a state dot |
| `zd-dot`, `zd-pill` | a state dot and a state label |
| `zd-progress` with one `<span style="flex: n">` for each part | a bar split by state |
| `zd-legend` | the key under a bar or a chart |
| `zd-chart`, `zd-bar` with `zd-label`, `zd-track`, `zd-fill`, `zd-num` | horizontal bars |
| `zd-callout` | a note with a colored edge |
| `zd-options`, `zd-option`, `zd-specimen`, `zd-notes` | choices side by side, each with a preview |
| `details.zd-fold` | a section that folds |

`data-state` on a dot, a pill, a bar, a row or a callout colors it: `working`, `review`, `blocked`, `done`, `warning`,
`idle`, `canceled`, `live` or `design`.

## Ready-made layouts

`kit/zen-kit.js` fills an element that has `data-zen-shell` from a JSON file, `data.json` unless `data-src` names another.
Each one is a function in that file's `shells`, which also shows the fields it reads. Change one, or add your own.

| Shell | Draws |
| --- | --- |
| `dashboard` | numbers, bar charts and tables |
| `compare` | options side by side, each with a preview, pros and cons |
| `wrapup` | how a finished piece of work went: goals against results, a timeline, lessons and what is left |
| `tracker` | work in groups with states. `zen page new tracker` gives the whole page |

## More parts

- `kit/designs.js` and `kit/designs.css` show HTML files as scaled, cropped previews: `mountDesigns(host, { groups })`.
- `kit/spec.js` and `kit/spec.css` draw a Markdown file with contents, callouts and diagrams. It needs the renderer in
  `vendor/`, which `zen page new spec` copies. Start from that template for a page that is mostly a document.
- `kit/page.js` and `kit/page.css` make a simple header from `data.json`: add `<header class="page-head">` as in the
  designs template.
- A button that calls `window.zen.send({ choice: 'a' })` sends the user's choice to you. `zen guide show` says how to
  wait for it.

## Rules

- Lead with the conclusion: the number, the state or the answer the user asked for.
- Lay it out for scanning: tables, color for state, short lines.
- Show only facts you can point to. Leave a part out when you have nothing true to put in it.
- Keep one page per piece of work and change it in place.
