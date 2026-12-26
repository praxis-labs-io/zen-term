# Spec

One Markdown document to read: a spec, a plan, a proposal or a design note, with contents beside it, callouts,
diagrams and code. It is a page of its own and needs no tracker.

This is a starting point, not a required format. What the user describes wins. See "Change the page" below.

```sh
zen pane open <folder>/index.html --drawer right --name <name>-spec
```

A Markdown file that needs none of the extras below opens as it is: `zen pane open ./spec.md --drawer right`.

## What to edit

- Keep the template’s page padding. Don’t add padding to `body`, `main` or a wrapper around the page.
- `spec.md` is the document. Replace all of the example. When the document lives in a repo, that file is the source:
  copy it here again when it changes.
- `data.json` holds `title` and `spec`, the file to draw. `items[]` and `designs[]` are optional.
- `boards/` holds the HTML files that `designs[]` names. Create it only when the document shows a design.

## Data

Leave out what the document doesn't use.

- `items[]` is `{id, title?, url?, state}`: work the document names by id. `state` is `queued`, `ready`, `waiting`,
  `working`, `review`, `ship`, `blocked`, `design`, `done` or `canceled`.
- `designs[]` is `{name, boards: [{name, views: [{src, width, height, crop?}]}]}`. `crop` is `{x, y, width, height}`.

## Markdown

The document stays plain Markdown, drawn by ZenTerm's own renderer. Open the first paragraph with what changes for
the reader. The page also understands:

- `> [!IMPORTANT]` makes a callout. `NOTE`, `TIP`, `WARNING` and `CAUTION` work too.
- `- [ ]` and `- [x]` make checkboxes.
- A `mermaid` code block draws a diagram.
- A `design` code block that holds a board's name shows that board.
- An id from `items[]` shows a dot for its state, and links when the item has a `url`. Other ids stay text.
- `##` and `###` headings fill the contents list. A relative link shows as plain text.

## Change the page

The headings in the example are one way to lay a spec out. Use the user's own headings and order when they have them.
When they ask for something this page doesn't do, change your copy.

| To change | Edit |
| --- | --- |
| the contents list, the item dots and the design embeds | `kit/spec.js` |
| the page's width, the contents list's place and anything else visual | `kit/spec.css`, or a `<style>` in `index.html` |
| what loads, or parts around the document | `index.html` |

Keep the page in the theme: read `--zen-*` variables, and never write a color or a font by hand. `vendor/` holds the
Markdown renderer. Leave it as it is.

## Rules

- Keep the headings that fit, and delete the rest. An empty section is worse than none.
- Put an unsettled question in a `WARNING` callout and name who answers it.
- Use a diagram for a flow or a state change that takes more than a paragraph to describe.
