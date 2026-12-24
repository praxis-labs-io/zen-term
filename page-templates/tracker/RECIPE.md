# Tracker

The live state of an epic or a batch of tickets: what is in flight, what waits on what, and what needs the user. It can
hold the spec and the design boards beside it.

Open it in the right drawer when that is free:

```sh
zen pane open <folder>/index.html --drawer right --name <name>-tracker
```

## What to edit

- `data.json` holds everything on the page. It starts with an example of the common fields.
- `spec.md` is a copy of the spec. Copy it again when the spec changes.
- `boards/` holds one HTML file for each design board, with whatever they load.
- Leave `index.html`, `tracker.css`, `tracker.js` and `kit/` alone unless the user asks for a different page.

## Where the facts come from

- Ticket ids, titles, priorities and blockers: the issue tracker.
- Pull request numbers, CI and merges: GitHub, read when you write the file.
- Helper names and states: `zen list`.

## Data

| Field | Holds |
| --- | --- |
| `title`, `updated`, `summary` | the header. `summary` is one line |
| `refs[]` | `{label, value}`, such as the project id |
| `link` | `{label, url}`, at the right of the tabs |
| `spec` | the Markdown file for the Spec tab. Leave it out to hide the tab |
| `designs[]` | groups of boards, below. Leave it out to hide the Designs tab |
| `needsYou` | `{title?, items[], after?}`: what the user has to do |
| `waves[]` | `{title, goal?, state?, items[]}` |
| `waves[].items[]` | a ticket: `{id, title, url, state}`, and any of the fields below |
| `decisions[]`, `gates`, `closed` | `{id?, text}`; `{title?, items: [{id, label, state}]}`; `{done, other?, items[]?}` |

A ticket can also have `priority`, `kind`, `size`, `repo`, `label`, `pr {n, url, ci}`, `helper {name, pane, state, word}`,
`model`, `routing`, `blockedBy[]`, `blocks[]`, `needsYou`, `note`, `details[]` and `branch`.

- `state` is `queued`, `ready`, `waiting`, `working`, `review`, `ship`, `blocked`, `design`, `done` or `canceled`.
- `ci` is `green`, `red`, `running`, `approved` or `merged`.

## Boards

A group is `{name, summary?, boards[]}`. A board has:

| Field | Holds |
| --- | --- |
| `name`, `summary` | the title, and one line on what the board shows |
| `status` | `final`, `proposed`, `changed` or `open`. Leave it out when nothing needs saying |
| `views[]` | `{name, src, width, height, crop?}`. The size is the HTML file's own. The first view is the thumbnail |
| `views[].crop` | `{x, y, width, height}`: the part to show, in the board's own pixels |
| `notes[]` | `{title, text}`, one per decision, numbered on the page |
| `links[]` | `{label, url}`, such as the tickets that build it |

- Crop the first view to the design itself. Offer the full board as a second view.
- `changed` means the build departs from the board. Say how in a note.
- A link ending `#design=<group>-<board>` opens one board, with both names in lower case and hyphens for spaces.

## Spec

The spec stays plain Markdown, drawn by ZenTerm's own renderer, so it looks as it does in a pane. Open the first
paragraph with what changes for the user. The page also understands:

- `> [!IMPORTANT]` makes a callout. `NOTE`, `TIP`, `WARNING` and `CAUTION` work too.
- `- [ ]` and `- [x]` make checkboxes.
- A `mermaid` code block draws a diagram.
- A `design` code block that holds a board's name shows that board.
- A ticket id from `data.json` becomes a link with a dot for its state. Other ids stay text.
- `##` and `###` headings fill the contents list. A relative link shows as plain text.

## Rules

- Update `data.json` and `updated` at each change of state.
- A row shows one status. Put the rest in `note` and `details`, which open on click.
- The page counts the tickets. Never write a total by hand.
- When a ticket is done, take it out of every `blockedBy`, and set a ticket with nothing left to wait on to `ready`.
- `needsYou` holds what the user must do, not what they may want to know.
