# Designs

Finished designs for the user to look through: every board at a glance, then one at a time with its views and notes. To
design something with the user, use `zen-design` instead. When a tracker exists for the work, use its Designs tab.

```sh
zen pane open <folder>/index.html --name <name>-designs
```

## What to edit

- `data.json` holds `title`, `summary`, `link {label, url}` and `groups[]`.
- `boards/` holds one HTML file for each design board, with whatever they load.
- Leave `index.html` and `kit/` alone unless the user asks for a different page.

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

## Rules

- Show only designs the user would choose between or approve. Leave out rejected drafts unless a group says why they stay.
- A note states a decision and its reason in one or two sentences.
- Thumbnails load when they scroll into view, so a snapshot of a page nobody has looked at may show them empty.
