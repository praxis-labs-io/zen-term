# Tracker

The live state of a piece of work: what is done, what is in flight, what waits on what, and what needs the user. The work
can come from an issue tracker, a Markdown list, a plan in a file or the conversation.

This is a starting point, not a required format. What the user describes wins. See "Change the page" below.

Open it in the right drawer when that is free:

```sh
zen pane open <folder>/index.html --drawer right --name <name>-tracker
```

## What to edit

- Keep the template’s page padding. Don’t add padding to `body`, `main` or a wrapper around the page.
- `data.json` holds everything on the page. Replace all of the example before you show the page.
- The page reloads when you save a file. Keep one tracker per piece of work and change it in place.

## Data

Only `title`, `groups[].items[].title` and `state` are needed. Leave out every field you have no fact for. A row without
it is complete, so never fill one in with a placeholder.

| Field | Holds |
| --- | --- |
| `title` | the header |
| `updated`, `summary` | when you last wrote the file, and one line on where the work stands |
| `refs[]` | `{label, value}`, such as a project or a milestone |
| `link` | `{label, url}`: where the work lives, if it lives somewhere with an address |
| `groups[]` | `{title?, goal?, state?, items[]}`. A plain list is one group with no title. Use more for phases, areas or milestones |
| `groups[].items[]` | `{title, state}`, and any of the fields below |
| `needsYou` | `{title?, items[], after?}`: what the user has to do |
| `decisions[]`, `gates`, `closed` | `{id?, text}`; `{title?, items: [{id, label, state}]}`; `{done, other?, items[]?}` |

An item can also have `id`, `url`, `owner`, `due`, `priority`, `kind`, `size`, `repo`, `label`, `note`, `details[]`, `blockedBy[]`,
`blocks[]`, `needsYou`, `branch`, `pr {n, url?, ci?}`, `helper {name, pane?, state?, word?}`, `model` and `routing`.

- `state` is `queued`, `ready`, `waiting`, `working`, `review`, `ship`, `blocked`, `design`, `done` or `canceled`.
- `owner` and `due` show at the right of the row, as "Maya · Due 28 Dec": on its second line, or beside the title when
  the row has one line. Write `due` as the date reads.
- `url` is the item's own address, in whatever tool holds it. With none, the row has no link.
- `blockedBy` and `blocks` name other items by `id`, or by title when they have none.
- `ci` is `green`, `red`, `running`, `approved` or `merged`.
- `label` replaces the word beside the state dot, for a status the states don't cover.

## Where the facts come from

Use what the user's work has. Never invent an id, a link or a status to fill a field.

- A list in a file or in the conversation: the titles as written, and the state you can show to be true.
- An issue tracker, if the user has one: ids, titles, priorities and blockers.
- A code host, if the work has changes under review: their numbers, checks and merges, read when you write the file.
- Helpers you started: their names and states, from `zen list`.

## Tabs

A new tracker is one page with no tab bar. Add a tab only when the user asks to see the spec or the designs beside
the tracker. A spec or designs on their own are pages of their own: `zen page new spec` or `zen page new designs`.

- **Spec tab.** Put the Markdown beside `data.json`, such as `spec.md`, and add `"spec": "spec.md"`. When the spec
  lives in a repo, that file is the source: copy it here again when it changes.
- **Designs tab.** Put one HTML file for each design in `boards/`, and add `"designs": [...]`, a list of groups.

The tab bar appears when `data.json` names either one. `link` sits at the right of the tab bar, or in the header when
there is no tab bar.

### Spec tab

The spec stays plain Markdown, drawn by ZenTerm's own renderer. The page also understands:

- `> [!IMPORTANT]` makes a callout. `NOTE`, `TIP`, `WARNING` and `CAUTION` work too.
- `- [ ]` and `- [x]` make checkboxes.
- A `mermaid` code block draws a diagram.
- A `design` code block that holds a board's name shows that board.
- An item's `id` in the text shows a dot for its state, and links when the item has a `url`.
- `##` and `###` headings fill the contents list. A relative link shows as plain text.

### Designs tab

A group is `{name, summary?, boards[]}`. A board has:

| Field | Holds |
| --- | --- |
| `name`, `summary` | the title, and one line on what the board shows |
| `status` | `final`, `proposed`, `changed` or `open`. Leave it out when nothing needs saying |
| `views[]` | `{name, src, width, height, crop?}`. The size is the HTML file's own. The first view is the thumbnail |
| `views[].crop` | `{x, y, width, height}`: the part to show, in the board's own pixels |
| `notes[]` | `{title, text}`, one per decision, numbered on the page |
| `links[]` | `{label, url}`, such as the work items that build it |

- Crop the first view to the design itself. Offer the full board as a second view.
- A link ending `#design=<group>-<board>` opens one board, with both names in lower case and hyphens for spaces.

## Change the page

When the user asks for something this page doesn't do, change your copy: its sections, columns, layout, states and
wording. Nothing here is fixed, and no other page shares these files.

| To change | Edit |
| --- | --- |
| what a row shows, or its columns | `row` in the `tracker` shell of `kit/zen-kit.js`, and the `.zv-row`, `.zv-hit` and `.zv-meta` rules in `kit/zen-kit.css` |
| the states, their words and colors | `ROLE`, `WORD` and `ROLEVAR` in the same shell |
| the counts and the filter at the top | `counts` and `filters` in the same shell |
| which sections show, and their order | the template the shell returns |
| the tabs | `index.html` and `tracker.js` |
| spacing, type and anything else visual | `tracker.css`, which loads last |

- For a table with the columns the user names, build the rows as a `<table class="zd-table">` in `row` and its group.
- Keep the page in the theme: read `--zen-*` variables, and never write a color or a font by hand.
- When the request is nothing like a tracker, start from `zen page new blank` instead.

## Rules

- Update `data.json` and `updated` at each change of state.
- A row shows one status. Put the rest in `note` and `details`, which open on click.
- The page counts the items. Never write a total by hand.
- When an item is done, take it out of every `blockedBy`, and set an item with nothing left to wait on to `ready`.
- `needsYou` holds what the user must do, not what they may want to know.
