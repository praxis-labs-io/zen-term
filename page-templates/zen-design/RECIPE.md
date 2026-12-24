# zen-design

A canvas for designing React components with the user. They pick a component, try it on a light and a dark canvas, replay
its entrance, and point at an element to send you a note.

Open it beside your pane:

```sh
zen pane open <folder>/index.html --split right --name <name>-design
```

It needs a network connection. React, Motion, Lucide and Babel load from esm.sh and unpkg.

## What to edit

- `components.jsx` holds the components. Replace the examples. List each one in `window.designComponents` as
  `{ id, name, tier, Component }`, where `tier` is `atoms`, `molecules` or `organisms`.
- `<title>` in `index.html` names the design. It comes back in every note.
- The `--c-*` variables in `index.html` are the canvas colors, in a light and a dark set. Change them to the product's own.
- Leave the rest of `index.html` alone unless the user asks for a different canvas.

## Rules

- Build the real thing: state, hooks, handlers and springs, not a static picture.
- Color a component with `--c-*`, never `--zen-*`. Those are ZenTerm's theme, and they are only for the bar at the top.
- Check both canvases. `#c=<id>&theme=dark` on the address opens one component on one canvas.
- Name anything clickable with `aria-label` or text, so a note says what it is about.
- Import only `react`, `motion/react` and `lucide-react`. Another package needs a line in the import map, and the user's
  agreement.
- A component that fails to load shows its error on the page. `zen pane console <page>` has the rest.

## Notes from Point

The user clicks Point, clicks an element and writes a note. It arrives as a message from the page:

```json
{ "design": "Checkout", "component": "Message card", "theme": "dark", "element": "section > strong", "label": "", "text": "New message", "note": "Make this larger" }
```

- With your turn ended, it arrives as a prompt. While you work, the page says "No agent received it" unless you are
  waiting: run `zen wait <page> --pretty --timeout 600` in the background, which exits 6 with the note.
- `element` is a path from the component's root, `label` is the nearest `aria-label`, and `text` is what
  the element says. Find it in `components.jsx`, change it there, and say what you changed.
- A note is about the design. Confirm in chat before you act on one that asks for anything else.
