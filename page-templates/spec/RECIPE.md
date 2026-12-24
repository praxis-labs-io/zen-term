# Spec

One Markdown spec, with contents beside it, callouts, diagrams, designs and live ticket links. When a tracker exists for the
work, use its Spec tab.

```sh
zen pane open <folder>/index.html --drawer right --name <name>-spec
```

## What to edit

- `spec.md` is the spec. When the spec lives in a repo, that file is the source: copy it here again when it changes.
- `data.json` holds `title`, `spec`, and optionally `tickets[]` and `designs[]`.
- `boards/` holds the HTML files that `designs[]` names. Create it when the spec shows a design.
- Leave `index.html`, `kit/` and `vendor/` alone unless the user asks for a different page.

## Data

- `tickets[]` is `{id, title, url, state}`. `state` is `queued`, `ready`, `waiting`, `working`, `review`, `ship`, `blocked`,
  `design`, `done` or `canceled`.
- `designs[]` is `{name, boards: [{name, views: [{src, width, height, crop?}]}]}`. `crop` is `{x, y, width, height}`.

## Markdown

The spec stays plain Markdown, drawn by ZenTerm's own renderer, so it looks as it does in a pane. Open the first
paragraph with what changes for the user. The page also understands:

- `> [!IMPORTANT]` makes a callout. `NOTE`, `TIP`, `WARNING` and `CAUTION` work too.
- `- [ ]` and `- [x]` make checkboxes.
- A `mermaid` code block draws a diagram.
- A `design` code block that holds a board's name shows that board.
- A ticket id from `data.json` becomes a link with a dot for its state. Other ids stay text.
- `##` and `###` headings fill the contents list. A relative link shows as plain text.

## Rules

- Keep the headings that fit, and delete the rest. An empty section is worse than none.
- Put an unsettled question in a `WARNING` callout and name who answers it.
- Use a diagram for a flow or a state change that takes more than a paragraph to describe.
