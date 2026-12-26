# Designs

Finished designs for the user to look through: every board at a glance, then one at a time with its views and notes.
It is a page of its own and needs no tracker.

This is a starting point, not a required format. What the user describes wins. See "Change the page" below.

```sh
zen pane open <folder>/index.html --name <name>-designs
```

## What to edit

- Keep the template’s page padding. Don’t add padding to `body`, `main` or a wrapper around the page.
- `data.json` holds `title`, `summary?`, `link? {label, url}` and `groups[]`. Replace all of the example.
- `boards/` holds one HTML file for each design, with whatever it loads. A design that is an image goes in a small
  HTML file that shows it.

## Boards

A group is `{name, summary?, boards[]}`. One group is enough for a few designs. A board has:

| Field | Holds |
| --- | --- |
| `name`, `summary` | the title, and one line on what the board shows |
| `status` | `final`, `proposed`, `changed` or `open`. Leave it out when nothing needs saying |
| `views[]` | `{name, src, width, height, crop?}`. The size is the HTML file's own. The first view is the thumbnail |
| `views[].crop` | `{x, y, width, height}`: the part to show, in the board's own pixels |
| `notes[]` | `{title, text}`, one per decision, numbered on the page |
| `links[]` | `{label, url}`, such as the work items that build it |

- Only `name` and one view are needed. Leave out every field you have no fact for.
- Crop the first view to the design itself. Offer the full board as a second view.
- `changed` means the build departs from the board. Say how in a note.
- A link ending `#design=<group>-<board>` opens one board, with both names in lower case and hyphens for spaces.

## Change the page

When the user asks for something this page doesn't do, change your copy.

| To change | Edit |
| --- | --- |
| the overview, a board's page, the status words | `kit/designs.js` |
| the grid, the sizes and anything else visual | `kit/designs.css`, or a `<style>` in `index.html` |
| the header, or parts around the boards | `index.html` and `kit/page.js` |

Keep the page's own parts in the theme: read `--zen-*` variables. A board keeps the colors of the design it shows.

## Rules

- Show only designs the user would choose between or approve. Leave out rejected drafts unless a group says why they stay.
- A note states a decision and its reason in one or two sentences.
- Thumbnails load when they scroll into view, so a snapshot of a page nobody has looked at may show them empty.
