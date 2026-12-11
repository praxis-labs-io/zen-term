# Chip style

A setting switches every chip that is not a brand between three styles. Only the chip
fill and the icon color change. Icons, size, shape, radius, sheen, edge, crossfade,
motion and the faint-row fade stay as built. Every style draws today's Lucide icons, and
no style draws a filled icon. Brand, artwork and catalog chips never change.

Design: the "Process icons" page of the ZenTerm Designs canvas. The boards are sketches;
the tokens and primitives are the truth.

## The setting

`chip-style` under Chrome in `docs/config/config`: `line` (default), `line-graphite`,
`line-solid`. A bad value is diagnosed and falls back to `line`. Settings > Appearance >
Chip Style, in the Theme group, is a Dropdown: Line, Line on Graphite, Line on Solid. It
writes the key, `line` included, and applies live. A change to the theme or the accent
redraws every open chip through `ConfigChange.theme`, and a change to the style through
`ConfigChange.chipStyle`; both call `reapplyThemeTrees`, which also refreshes an open
Settings row after a hand edit.

`IconBadge.reapplyTheme()` picks the colors from the style. The icon comes from the
process alone, so a style change never swaps it.

## What each style draws

| Look | line | line-graphite | line-solid |
| --- | --- | --- | --- |
| Shell, neutral chrome, unmapped | chipRaised, icon in ink(.normal) | graphite, white icon at 90% | as in line |
| Process kind with a hue | chipRaised, icon in ink(.normal) | graphite, white icon at 90% | the kind's deepened hue, white icon |
| Purpose | hue at badgeTint, icon in the hue | graphite, white icon at 90% | the deepened purpose hue, white icon |
| Warning | warning at badgeTint, icon in warning | graphite, icon in lifted warning | deepened warning, white icon |
| Accent (running mode) | accent at badgeTint, icon in accent | graphite, icon in lifted accent | deepened accent, white icon |
| Muted (closed) | chipRaised, icon in ink(.muted) | graphite, white icon at 45% | as in line |
| Faint | the line chip at the faint alpha | the graphite chip at the faint alpha | the line chip at the faint alpha |

A black or white accent falls back to neutral in every style. Graphite stays dark on
light themes.

### Process kind hues

A kind's hue is a field on `ProcessIcon`, not on its icon: Tool and Build share hammer,
and only Build has a hue.

| Kind | Hue in `line-solid` |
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

- **Graphite** `#3A3A3C`, the white icon of the graphite and solid styles, the graphite
  icon's 90% alpha and the 45% muted alpha are theme-independent, named once in
  `ChromeThemeDeriver` beside `lightCeiling` (`graphiteChip`, `whiteGlyph`,
  `graphiteGlyph`, `graphiteMutedGlyph`), and listed as
  exceptions in `docs/design-system.md`.
- **Deepened hues.** `ChromeThemeDeriver` darkens every ANSI slot, which covers the six
  hues and any accent, and `warning`, toward black in 1% steps until white reaches 4.5:1,
  once per theme, and stores them on `ChromeTheme` (`deepened(_:)`, `deepenedWarning`).
  The 4.5:1 is measured on the flat tile, before the shared chip sheen. A hue that
  already passes is used as is. A test checks every hue a chip can take on every
  bundled theme and accent.
- **Lifted hues.** For the graphite style's colored icons, `ChromeThemeDeriver` blends
  every ANSI slot and `warning` toward white in 1% steps until the hue reaches 3:1 on
  the flat graphite tile, before the shared chip sheen, the WCAG floor for icons, once per theme, and stores them on `ChromeTheme`
  (`lifted(_:)`, `liftedWarning`). A hue that already passes is used as is. A test
  checks every slot and warning on every bundled theme.

## Tickets

1. **ZEN-1223** Add the setting with `line`, `line-graphite` and `line-solid`, the
   deepened hues, the kind hues and the contrast test.

## Decided without a board

Drew can overrule each of these after testing: warning and accent keep their color on
the graphite icon, lifted only as far as 3:1 needs; kind hues step aside for the accent; graphite stays dark on light
themes; no kind takes red, so Build is yellow and Secrets magenta; graphite is a named
theme-independent exception; Terminal, Find and Scroll Mode at rest, Tool, App and the
tab-bar Worktree are neutral; catalog chips never change.
