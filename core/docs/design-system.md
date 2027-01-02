# Design system

The rules both desktop apps follow. The values live in code: `ChromeTheme` in `core/crates/zenterm-core/src/theme.rs`, and the space, shape, type and motion tokens in `core/crates/zenterm-core/src/tokens.rs`. When this doc and the code disagree, the code wins and this doc gets fixed. The Mac's own primitives are in [Mac components](../../apps/macos/docs/components.md).

A design board is a sketch of an idea. Map it onto these tokens, and never copy a value off it.

## Color

Every color comes from the theme. A literal ignores a theme the person brought, and washes out on a light one. System colors follow the desktop's appearance, not the theme, so they are banned too.

### Roles

| Role | Means |
|---|---|
| `background` | The window and every surface on it, except a float, which takes its tier's raised fill |
| `foreground` | The base every ink and fill is derived from |
| `accent` | Pane focus, the primary action, loading |
| `on_accent` | Text and rings on an accent fill, and nowhere else |
| `working`, `done`, `blocked` | An agent mid-turn, finished, or asking for approval. ANSI yellow, blue and red, whatever the accent |
| `positive` | Success, completed, kept |
| `warning` | Caution: proceeding has a cost |
| `destructive` | Loss, deletion, errors |
| `info` | A neutral notice |
| `cursor` | The accent, painted on carets and on chrome that marks where focus will land |

Agent states never borrow `info`, `positive`, `warning` or `destructive`. A role that is missing is added to `ChromeTheme`, never written as a literal.

### Ink

Text and icons take one of four weights. There is no fifth: a place that wants a weight between two has too many tiers.

| Weight | For |
|---|---|
| `normal` | Active or hovered: body text, a current item, a hovered control |
| `subtle` | A control at rest, or a row that is here but not current |
| `muted` | What recedes: captions, hints, counts, placeholders, section labels |
| `faint` | Quieter than what it sits beside: a disabled label, something closed or out of reach |

The paragraphs of a rendered Markdown page are the one exception (`reading_ink`).

A light theme's weights are stronger than a dark one's, solved per theme. Read the alpha from `ink_alpha`, never from the level.

### Fills

- **A control's state** takes `fill` at `rest`, `hover` or `active`.
- **A divider, border or swatch ring** takes `structural`.
- **A colored wash** takes `tint`, with a named alpha such as `BADGE_TINT`.

A raw alpha is tuned for one background and fails on the next theme.

### Accent

Accent is rare. It marks:

- the focused pane, while another pane or drawer shares the screen
- the primary button, and a switch that is on
- loading, and something live: a hidden tool still running, Keep Awake holding
- where a drag will land
- tinted badges and chips, and selected text

It is never text, a check mark, a selection fill or a state fill. A control's keyboard ring is `focus_ring`, which is neutral.

### Program chips

A program chip is a small app icon for what runs in a pane. A brand's colors belong to the brand, so they are the same on every theme and live in one registry. No other code names one.

- **Brand color means a program runs,** or a page shows a file of that kind. A resting shell and a worktree never take one.
- **Red is never a chip's own color.** It means blocked.
- **A chip whose hue matches the accent's steps aside,** so two groups never look alike.
- **The icon style is the person's choice** (`icon-style`). Each style must work on both built-in themes.

## State

One ladder for every control and row:

| State | Rule |
|---|---|
| Rest | Rows clear. Fields, keycaps and filled buttons at `rest` |
| Hover, pressed | `hover` |
| Keyboard cursor | `active`. In a list that opens and closes, the cursor is the focus |
| Focused | Controls: a `focus_ring`, with fill and ink unchanged. On an accent fill the ring is `on_accent`. Rows: `hover`, stacked on a current row's `active`, never a ring |
| Current | Pick lists: a check mark only. Nav, tabs and segments: `active` |
| Disabled | `faint` ink, with no hover and no ring |

- **In a list that opens and closes,** hover moves the keyboard cursor, so one row is lit at a time. In a list that stays, hover does not move focus.
- **A row acts on mouse up.** Up and Down stop at the ends.
- **Focus changes a border's color, never its width.** The focused pane is the one exception, and only while another pane or drawer shares the screen. A lone pane, a zoomed pane and a float show no focus mark.
- **A control that can't act here hides.** It is not left to fail with a message. A command that still makes sense stays, and a refusal says why.

## Type

| Role | For |
|---|---|
| `display` | The largest heading on a surface |
| `title` | A card, modal or section title |
| `body` | Default text |
| `small` | Secondary text and button labels |
| `caption` | Details, notes, counts |

Code, commands, paths and keycaps take the monospace face. Numbers that change in place take tabular digits.

## Space and shape

A size is one token, never arithmetic on tokens. Layout math that combines measurements names each term. A value off the scale means the layout needs fixing, not a new step.

## Elevation

Every float has a 1 px edge, a shadow tier and that tier's raised fill. Never paint a float with `background`, and never build a shadow by hand: its strength is solved per theme.

| Tier | For |
|---|---|
| `overlay` | Anything anchored: popovers, dropdowns, tooltips, hover cards |
| `float` | Toasts, cards, the floating sidebar, tool floats |
| `modal` | Modals |

While a tool float or a float pane is up, each pane under it fades toward its background by `PANE_VEIL`. Palettes, menus and forms do not veil.

## Motion

Motion shows direction: tabs move sideways, and workspaces move up and down. It also shows what an agent changed and where it went.

- **A move starts from where the thing is drawn,** so an interrupted one turns around without a jump.
- **A surface grows from where it lives:** a float from its button, a popover from its trigger, a menu opened at the pointer from the pointer.
- **A key inside a list and a switch between palettes answer at once,** with no motion.
- **Reduce Motion is checked inside the motion helpers,** and a completion still runs under it.
- **A curve and a duration come from the motion tokens.** Debounces, polls and timeouts are not motion, and stay with their owner.

## Extending it

Ask before adding a role, a token, a tier or a primitive, and before changing a motion value. Those were approved as they are. A new role or token goes in `zenterm-core`. The Mac keeps its own copy of the space, type and motion tokens in Swift, in `apps/macos/Sources/ZenTerm/Tokens/`, so a change to one of those is made in both.
