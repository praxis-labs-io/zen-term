# Icon style

A setting switches every chip that is not a brand between three styles. Only the chip
fill and the icon color change. Icons, size, shape, radius, sheen, edge, crossfade,
motion and the faint-row fade stay as built. Every style draws today's Lucide icons, and
no style draws a filled icon. Brand, artwork and catalog chips never change.

Design: the "Process icons" page of the ZenTerm Designs canvas. The boards are sketches;
the tokens and primitives are the truth.

## The setting

`icon-style` under Chrome in `docs/config/config`: `tinted`, `neutral`,
`solid` (default). A bad value is diagnosed and falls back to `solid`. Settings > Appearance >
Icon style, in the Theme group, is a Dropdown: Solid, Tinted, Neutral. Each item, and
the closed button, leads with a Workspace chip drawn in that item's style
(`ListRow.Leading.process(_:style:)`, which sets `IconBadge.style`). It
writes the key, `solid` included, and applies live. A change to the theme or the accent
redraws every open chip through `ConfigChange.theme`, and a change to the style through
`ConfigChange.iconStyle`; both call `reapplyThemeTrees`, which also refreshes an open
Settings row after a hand edit.

`IconBadge.reapplyTheme()` picks the colors from the style. The icon comes from the
process alone, so a style change never swaps it.

## What each style draws

| Look | tinted | neutral | solid |
| --- | --- | --- | --- |
| Shell, neutral chrome, unmapped | chipRaised, icon in ink(.normal) | as in tinted | as in tinted |
| Process kind with a hue | chipRaised, icon in ink(.normal) | as in tinted | the kind's deepened hue, white icon |
| Purpose | hue at badgeTint, icon in the hue | chipRaised, icon in ink(.normal) | the deepened purpose hue, white icon |
| Warning | warning at badgeTint, icon in warning | chipRaised, icon in warning | deepened warning, white icon |
| Accent (running mode) | accent at badgeTint, icon in accent | chipRaised, icon in accent | deepened accent, white icon |
| Muted (closed) | chipRaised, icon in ink(.muted) | as in tinted | as in tinted |
| Faint | the tinted chip at the faint alpha | as in tinted | the tinted chip at the faint alpha |

`neutral` is `tinted` with every hue tint removed, so a chip in it uses the same
tokens as a neutral chip on every theme. A black or white accent falls back to neutral in
every style.

### Process kind hues

A kind's hue is a field on `ProcessIcon`, not on its icon: Tool and Build share hammer,
and only Build has a hue.

| Kind | Hue in `solid` |
| --- | --- |
| Shell | none, neutral |
| Agent | magenta |
| Remote | blue |
| Timer | yellow |
| Build | yellow |
| Package | yellow |
| Tests | green |
| Files | blue |
| Search | cyan |
| Reader | cyan |
| Logs | yellow |
| Monitor | green |
| HTTP | blue |
| Multiplexer | magenta |
| Secrets | magenta |
| Database | cyan |
| Editor | green |

ANSI red is reserved for blocked (`docs/design-system.md`), so no kind takes it. A kind's
hue steps aside to neutral when the accent shares its hue family (`AccentSlot.family`),
as the purpose tints do, so a kind never reads as the accent's group. A kind has no
fallback hue.

## Derived colors

- **White icon.** The solid style's white icon is theme-independent, named once in
  `ChromeThemeDeriver` beside `lightCeiling` (`whiteGlyph`), and listed as an exception
  in `docs/design-system.md`.
- **Deepened hues.** `ChromeThemeDeriver` darkens every ANSI slot, which covers the six
  hues and any accent, and `warning`, toward black in 1% steps until white reaches 4.5:1,
  once per theme, and stores them on `ChromeTheme` (`deepened(_:)`, `deepenedWarning`).
  The 4.5:1 is measured on the flat tile, before the shared chip sheen. A hue that
  already passes is used as is. A test checks every hue a chip can take on every
  bundled theme and accent.

## Tickets

1. **ZEN-1223** Add the setting with `solid`, `tinted` and `neutral`, the
   deepened hues, the kind hues and the contrast test.

## Decided without a board

Drew can overrule each of these after testing: kind hues step aside for the accent; no
kind takes red, so Build is yellow and Secrets magenta; Terminal, Find and Scroll Mode at rest, Tool, App and the
tab-bar Worktree are neutral; catalog chips never change.
