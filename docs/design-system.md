# Design system

The chrome's tokens and the rules for using them. The code is the source of truth: when
this doc and the code disagree, the code wins and this doc gets fixed. A design board is
a sketch of an idea, never a spec: map it onto these tokens and primitives, never copy a
value off it. Values live in the token files, so this doc names tokens and never repeats
a number.

## Color

Everything in the chrome resolves from `Theme.current`. Chrome UI takes
`Theme.current.chrome` (`ChromeTheme`); a terminal surface takes
`TerminalSurfaceConfig(theme: .current)`, which adds the config's font to `Theme.current.terminal`.

### Roles

| Role | Means |
|---|---|
| `background` | The window and every surface on it except a float, which takes its tier's raised fill. See [Elevation](#elevation) |
| `foreground` | The base every ink and fill is derived from |
| `accent` | Pane focus, the primary action, loading. See [Accent](#accent) |
| `onAccent` | Text and rings on an accent fill, and nowhere else. The background or the foreground, whichever contrasts more with `accent` |
| `working` | An agent mid-turn. ANSI yellow, whatever the accent |
| `done` | An agent that finished its turn, on its Agents row, its tab and its workspace's sidebar row. ANSI blue, whatever the accent |
| `blocked` | An agent asking for approval. ANSI red, whatever the accent |
| `positive` | Success, completed, kept |
| `warning` | Caution: proceeding has a cost |
| `destructive` | Loss, deletion, errors |
| `info` | A neutral notice |
| `cursor` | The accent, painted onto the terminal cursor too, a text field's caret, and chrome that marks where the cursor or focus will land |

Agent state roles are their own and never borrow `info`, `positive`, `warning` or `destructive`.

`ChromeTheme` and the rules that derive it live in `zenterm-core`'s `theme` module, for both apps. A role
the chrome needs and it lacks is added there. Never a literal. `ChromeTheme+Mac` turns its values into
`NSColor`.

### Ink

Text and icons take `chrome.ink(_:)`, never an alpha. Four weights, no fifth:

| Weight | For |
|---|---|
| `.normal` | Active or hovered: body text, a current item, a hovered control |
| `.subtle` | A control at rest, or a sidebar row that is here but not current: a toolbar icon, an inactive tab, a secondary button label |
| `.muted` | What recedes: captions, hints, counts, placeholders, section labels |
| `.faint` | Quieter than what it sits beside: a disabled label, a hint opposite a caption |

A site that wants a weight between two of these has too many tiers. The one exception is
`--zen-ink-reading`, for the paragraphs of a rendered Markdown page and nothing else: long text sits a
step under its headings and bold words, which take `.normal`.

On a light theme each weight is stronger than its dark alpha, solved per theme so it holds
the contrast it holds on Zen Ink: on Zen Paper, 3:1 for `.faint`, 4.5:1 for `.muted` and 7:1
for `.subtle`, on the window shell and on a pane. Read a weight's alpha from
`chrome.inkAlpha(_:)`, never from the level.

### Fills

Three ways in, never a raw alpha:

- **A control's interactive states** take a tier, `chrome.fill(.rest / .hover / .active)`.
  A light theme draws them lighter than a dark one, since dark ink reads heavier on paper.
- **Structural fills** (a divider, a border, a swatch ring) take `chrome.structural(_:)`
  with `.hairline`, `.border`, `.divider` (the toolbar's group dividers) or `.swatchRing`.
- **A role-toned surface behind text** takes `chrome.tint(_:alpha:)` with `ChromeTheme.badgeTint`
  or `.flashTint`. It sits outside the per-theme fill scale, so it never goes next to a
  sibling `fill(_:)`.
- **The Settings nav** uses `chrome.background` from Search through the version footer. The detail page keeps the raised modal fill. Search and the first nav row are separated by `s8`.
- **A Settings group** fills with `chrome.structural(.settingsGroup)`, a quiet surface lighter than a resting control fill. It has no border or dividers. The fill extends `s10` past the content on both sides so page titles, section captions and row text share a leading edge. Vertical insets are `s4`. Machines, Workspaces and Tools use the same fill on each row with `s6` between rows. Hover and focus cover the row from edge to edge.
- **A Markdown callout** (`CALLOUT_HUES` in `zenterm-core`) fills with its ANSI hue at `CALLOUT_TINT` over the page. Its title
  is that hue, blended toward black or white in 1% steps until it reaches `SOLID_GLYPH_CONTRAST` on the fill
  (`legible` in `zenterm-core`).
- **A Markdown link** (`--zen-link`) is the accent, blended the same way until it reaches `SOLID_GLYPH_CONTRAST` on the
  page and on all five callout fills. An accent that already does is unchanged. Code in a link (`--zen-link-code`)
  does the same against the code fill over each of them.

### Accent

Accent is rare. It goes in these places only:

- The focus border of a pane while another pane or drawer shares the screen, and a shortcut being recorded.
- The primary button's fill, labeled and ringed in `onAccent`. Showcase's dimensional action uses a background surface with an accent glow, rim and keyboard outline. Its label takes the accent, shifted toward the foreground for contrast.
- The outline symbol of the current page in the Settings nav.
- Loading: `Spinner` and the update progress bar. An agent's spinner takes `working` instead.
- The origami mark on the sidebar update card and in the update dialog. On the card a critical update takes `warning` instead. The dialog's stays accent.
- The light on a `LitGlassView`: a corner glow, a `tint` at `hairline` that fades to clear, or the shared light over the onboarding step cards (see [Lit glass](#lit-glass)). A step card's outline symbol takes accent too.
- The live `StateDot`: a toolbar button's background dot, the collapsed sidebar's toggle while Keep Awake is on, the collapsed sidebar's update button, and the workspace form's opens-focused tab.
- An on `ToggleSwitch`'s track, its knob in `onAccent`.
- The Keep Awake cup while a hold is on, in the sidebar footer and the Keep Awake popover's header. In the footer the display glyph replaces the cup while the display is held on. Near the battery stop the footer's glyph takes `warning` instead.
- Role-toned `tint` surfaces: icon badges, the Workspaces chips, the find and scroll mode chips, focused text selection, the scroll flash.
- The mark of a dragged pane's drop (`PaneDropOverlay`): an area or a drawer's bar in a `tint` at `badgeTint` edged in accent at `Border.paneFocus`, since the pane takes focus where it lands, an `InsertionLine`, and the accent fill of a drawer bar's label.
- The mark of a drag over the tab bar or the nav (`NavDropOverlay`): the chip or row that takes the drop in a `tint` at `badgeTint` edged at `Border.width`, and a reorder's `InsertionLine`.

Outside that Showcase action, a control's focus or edit ring takes `chrome.focusRing`, a neutral. Never accent text, an
accent check mark, an accent selection or state fill, or `accent.withAlphaComponent`.

### Banned

`NSColor(white:)`, `.white`, `.black`, raw hex, literal palette values, and AppKit
system and semantic colors (`.secondaryLabelColor`, `.placeholderTextColor`, a text
field's default placeholder tint, a field editor's default caret and selection). They
follow the macOS appearance, not the theme.

- Text fields edit through `ChromeTextView`, which `HostWindow` vends as the field
  editor; a field calls `applyThemedEditor()` on a theme change.
- The exceptions are the shadow's black in `FloatShadow`, whose strength is solved per
  theme, the white a light theme's raised fill lifts toward, a process chip's brand
  colors (below), and the white glyph of the solid icon style (`ChromeTheme.whiteGlyph`). Any other theme-independent value (an alpha mask) carries a one-line why.

### Process chips

A process chip (`IconBadge(process:size:)`) is a small app icon for what runs in a pane. A
brand's fill and glyph colors belong to the brand, not the theme, so they stay the same on
every theme. They live in `ProcessIcon`'s registry and nowhere else; no call site names
one. Everything else comes from the system: the shape (`Radius.icon(_:)`, continuous
corners), the size and mark box (`IconBadge.Size`), the edge (`structural(.border)`,
at `Border.width`) and the sheen (`ChipSheen`), a fixed alpha mask lit from 12° left of straight above that every chip shares, and a machine emblem's tile in a longer, lighter spread.
On a light theme a fill that stands off the window shell (`chrome.standsOffShell(_:)`) takes no edge and the lightest foot shade, since dark ink over a brand hue reads as dirt. A chip near the shell's own color keeps its edge and a foot shade between that and a dark theme's.
A pane header's link chips (`ProcessIcon.disconnected`, `.reconnecting`, `.waiting`, `.notConnected`), a failed page's badge (`.notConnected`, `.missingFile`, `.missingFolder`) and a workspace picker row whose worktrees could not be read (`.unreadableWorktrees`) take a soft `tint(_:alpha:)` of `warning` at `badgeTint` over `chipRaised`, behind the glyph in `warning`. A chip with no brand (a shell, a generic program, a worktree in a tab) takes `chipRaised`, a lift a
step above the floats solved like the raised fills, and `ink(.normal)`. Brand color means a
program runs, or a page shows a Markdown, HTML or JSON file, so a resting shell and a
worktree are never branded. A page showing a site draws the site's favicon in its own colors on `chipRaised`
(`ProcessIcon.Look.favicon`), in every icon style, and the Web chip when the site has none. A file keeps its kind's
chip. A purpose tint names a
group (`ProcessIcon.Purpose`): a soft `tint(_:alpha:)` of an ANSI hue at `badgeTint` over
`chipRaised`, behind the glyph in full hue. Workspaces, worktrees and machines take the accent, or
draw neutral on a black or white accent. A pane header's find and scroll mode chips take the accent the same way while the mode runs. Tabs take cyan, Panes yellow, Window blue, each moving to
its fallback (magenta, green, magenta) when the accent shares its hue family, so no two groups
match. Terminal, Tools and App are neutral. ANSI red is never a fixed purpose tint: it is
`blocked`. Process marks are never SF
Symbols, except a tool float's own icon in its palette row and header (`ProcessIcon.toolFloat`), which is
an icon picker name: a picked symbol draws neutral, a picked brand mark its brand's chip. A
generic chip's glyph is Lucide, unmodified. In a row, a chip leads it
(`ListRow.Leading.process`, at `.small`): an Agents row, a sidebar workspace or worktree row, and a
palette row. A sidebar worktree's chip starts under its workspace's title (`ListRow.Nesting.underTitle`). A worktree's closed parent leads with a neutral chip faded to faint opacity like its title (`ProcessIcon.faded`).

The colors above are the `tinted` icon style. `icon-style` picks the style, `solid` by default, and
`IconBadge.reapplyTheme()` reads it unless the chip names its own (`IconBadge.style`, set
through `ListRow.Leading.process(_:style:)`), so a change redraws every chip through
`ConfigChange.iconStyle`. `neutral` is `tinted` with every hue tint removed: every chip
but a brand, artwork, favicon or catalog chip takes `chipRaised` and the neutral chip's ink. A warning
chip and a running mode's accent chip keep their hue on the glyph, with no tint behind it.

In `solid` a hued chip sits on a deepened hue behind a `whiteGlyph` glyph: a purpose
chip on its purpose hue, a running mode on the accent, a link chip on `warning`, and a
process kind on its own hue (`ProcessIcon.hue`). Agent, Multiplexer and Secrets take
magenta, Remote, Files, HTTP, Web, Image, Video and Document blue, Timer, Build, Package and Logs yellow, Tests, Monitor
and Editor green, and Search, Reader and Database cyan. Shell and Tool have none, and no
kind takes red. A kind steps aside to neutral when the accent shares its hue family
(`ProcessIcon.solidHue(beside:)`). Every other chip, muted and faint included, draws as in
`tinted`. The deepened hues are tokens on `ChromeTheme` (`deepened(_:)` for each ANSI slot,
`deepenedWarning`): `zenterm-core` blends each theme hue toward black in 1%
steps until `whiteGlyph` reaches `SOLID_GLYPH_CONTRAST` (4.5:1) on the flat tile, before the
shared chip sheen, and a hue that already does is used as is.

## Empty lists

Use `EmptyState` when a Settings list has no items and offers an Add action. It combines a large `IconBadge`, a title and a sentence in the detail viewport, with the page's single primary Add action in the pinned footer beside its hint. The empty list has no fill, centers the state in the available viewport and scrolls when constrained. Use `EmptyStateLabel` for a muted informational line when there is no action to offer.

## State

One ladder for every control and row:

| State | Rule |
|---|---|
| Rest | Rows clear. Fields, keycaps and filled buttons `fill(.rest)`. Text `ink(.normal)`, controls `ink(.subtle)`; a sidebar title by where it stands (Components) |
| Hover | `fill(.hover)` |
| Keyboard cursor | `fill(.active)`. In a transient list (palette, dropdown, menu) the cursor is the focus |
| Focused | Controls and buttons: a `focusRing` ring at `Border.width`, fill and ink unchanged; on an accent fill (the primary button, a switch that is on) the ring is `onAccent`, inset by `Border.width`. Rows: `fill(.hover)`, stacked on a current row's `fill(.active)` (`fill(.hover, over: .active)`), never a ring |
| Current | Pick lists: a check mark only. Persistent nav, tabs and segments: `fill(.active)` |
| Pressed | Looks like hover |
| Disabled | `ink(.faint)` on every variant. Controls keep `fill(.rest)`; no hover, no ring |

In a transient list, hover moves the keyboard cursor, so one row is lit at a time and ↑/↓
continue from the row the pointer chose. A persistent list shows keyboard focus as the fill,
and hover does not move it. In every row list a row activates on mouse up, and ↑/↓ stop at
the ends. Focus changes a border's color, never its width. The one exception is the focus
halo: the focused pane or drawer steps up to `Border.paneFocus` in accent only while another pane
or drawer shares the screen. Nothing else wears it, so a lone or zoomed pane and a float show
none.

## Type

Use `ChromeType.font(_:weight:face:)` for chrome. Showcase uses bundled Inter through
`ChromeType.Showcase` for headings, supporting copy and dimensional actions. An onboarding step's
heading takes `Showcase.step`. The example pickers, rows and shortcuts keep their native fonts. Outside onboarding, only the update surfaces use Showcase: the dialog's heading in
`Showcase.heading`, and one `ShowcaseAction` at `.sidebar` on the card or `.footer` in the dialog.

| Role | For |
|---|---|
| `display` | The largest heading on a surface |
| `title` | A card, modal or section title |
| `body` | Default text |
| `small` | Secondary text and button labels |
| `caption` | Details, notes, counts |

Weights are `.regular`, `.medium` and `.semibold`; each role has a default. Faces are
`.text`, `.mono` (code, commands, paths, keycaps) and `.digits` (numbers that change in
place). A section heading or field caption is a `SectionCaption`: a heading in Title Case, a field
caption in sentence case, in `ink(.muted)` unless its `ink` says otherwise: an offline machine's
heading takes `.faint`, and the sidebar's top Workspaces and Agents
captions take `.subtle`, the footer buttons' ink.

A rendered Markdown page reads at `title` size, with `display` for its second-level headings.
`ChromeType.Reading` adds what the roles lack: `heading` for the first level, `subheading` for the third,
`table` for cells, and `tracking` for the two largest headings. No chrome view takes a `Reading` size.

## Space and shape

All in `ChromeMetrics`. A size is one token, never arithmetic on tokens. Layout math that
combines measurements stays, with each term named. A value off a scale means the layout
needs fixing, not a new step.

| Token | For |
|---|---|
| `Spacing.s2` to `Spacing.s32` | Gaps, insets, padding |
| `Spacing.controlInset` | A control's horizontal padding |
| `Spacing.navSectionGap` | The gap between sections in the main sidebar |
| `Spacing.settingsNavSectionGap` | The smaller gap before Machines and Support in Settings |
| `Spacing.modalInsets`, `Spacing.modalSectionGap` | A modal's padding and the gap between its sections |
| `Height.xs`, `.sm`, `.control`, `.lg`, `.xl` | Control and row heights. `.control` is the standard control or row |
| `Height.settingsRow` | The minimum height for a Settings row |
| `Reading.column`, `.diagram` | The widest a rendered Markdown page's text and its diagrams run |
| `Reading.sectionGap` | The space above a second-level heading on that page |
| `Reading.cell` | The narrowest a table's last column gets there before the table scrolls |
| `Radius.inline` | A keycap, and inline code and a checklist box on that page |
| `Radius.control` | Controls and rows |
| `Radius.surface` | Cards, popovers, floats. A tooltip takes `Radius.control` |
| `Radius.tile` | Large tiles |
| `Radius.capsule(_:)` | A fully rounded end, from the view's height |
| `Radius.icon(_:)` | A process chip's app-icon corner, from its side |
| `Border.width` | Every border, edge and focus ring |
| `Border.paneFocus` | A focused pane |
| `Icon.xs`, `.sm`, `.md`, `.xl` | SF Symbol point sizes. Machine tiles crossfade between the machine and action glyphs at `.sm` on hover or keyboard focus. |
| `Icon.slot` | The box an icon sits in beside a label |
| `ControlWidth.number`, `.text`, `.list`, `.fontFamily` | A Settings or form control's width: a number field, a text field, a dropdown or list and a palette's actions menu, and the font family dropdown |
| `ControlWidth.paneTitleMax` | The widest a page header's title grows |
| `ControlWidth.paneTitleMin` | The narrowest a page header's title truncates to: with less room it hides |
| `ControlWidth.paneAddressMin` | The narrowest a page header's address pill holds before controls collapse |
| `StepCards` | An onboarding step's two cards: their size range, padding, rows and footer |
| `GlassLight` | The light several pieces of glass share: the size of its glow and its glint, and how much each piece shows |
| `PaneState.messageWidth` | Where a state shown in place of a pane's content, such as a failed page, wraps its message |
| `Modal.compact`, `.standard`, `.palette`, `.wide` | A modal's or palette's width. `Modal.palette` also caps the page address picker. `Modal.settingsHeight` is the Settings card's height |

A pane and the floating sidebar take `Radius.surface` on every corner except those in a window corner,
which stay concentric with the window. `CardCorners` decides each corner from the card's place in
the window, and `CardOutlineView` draws the fill and edge that one layer radius cannot.

`panelGap` is window layout, set from config, not a design token. `windowGutter` and
`footerGap` are fixed window layout.

A `Width`, `Size`, `Side`, `Thickness`, `Length` or `Diameter` name is for a true shape
dimension only. A drawing proportion that is not chrome takes
`// swiftlint:disable:next <rule>`.

## Elevation

Every float has a 1pt `FloatShadow.edge`, a shadow tier applied with
`FloatShadow.apply(_:to:)`, and its tier's raised fill, `chrome.raised(_:)`. `CardChrome`
applies all three. Never build an `NSShadow` by hand, and never paint a float `background`.

The raised fill steps the window color lighter by the tier's `lightening` in L\*, solved per
theme in `zenterm-core`: toward the foreground on a dark theme, toward white on a light one,
clamping where there is no room left. A dark float stops halfway to its ink, so text on it stays legible. The overlay lifts most, since it opens on other floats. A
tool float's terminal host keeps the terminal background.

On a light theme the window shell (`chrome.frame`) sits a step darker than `background`, so
a pane reads as a sheet lying on it, and a shadow takes the shape macOS casts: wide, soft
and falling well below its card (`chrome.shadow(_:)`), since a light window shows it
whole. A dark theme's shell is its background, and its 1pt edge carries the depth.

| Tier | For |
|---|---|
| `.overlay` | Anything anchored: popovers, dropdowns, tooltips, hover cards, the tooltip under a drag |
| `.float` | Toasts, cards, the floating sidebar, tool floats |
| `.modal` | Modals. `CardChrome`'s default |

A drawn shadow (one outside a see-through card) is an `OutsideShadowView(tier:)`, pinned
around its card with `surround(_:)`. The room it paints into is `chrome.shadow(_:).room`:
the tier's `reach` on a dark theme, more on a light one.

While a tool float or float pane is up, each pane under it fades toward its own background
through `PaneVeilView`, at `ChromeTheme.paneVeil` as a layer opacity. The gaps between panes
stay as they are. Palettes, menus and forms do not veil. A modal that sets `ModalShell.dimsWindow` (the update
dialog) dims the whole window behind it, sidebar and footer included, through `ModalDimView` at the same
`paneVeil`.

### Lit glass

A `LitGlassView` is a lit surface: a gradient fill, a fine bright edge and a light. `.corner` puts a still accent
glow in one corner. `.shared` puts one light over several pieces of glass, and whoever owns the light places it
with `placeLight(at:)`. Onboarding's two step cards and the tile on the left one share theirs. It follows the
pointer, and stays at rest with Reduce Motion. `LitGlassPalette` derives the colors of shared glass from the theme, with
one set for dark themes and one for light.

## Motion

Animation goes through `Motion`. Its helpers check Reduce Motion themselves, except
`drawerSlide`, whose callers do. Under Reduce Motion a completion runs synchronously, except
`slideFade`'s, which still fades.

Motion shows direction (tabs move sideways, workspaces move up and down), and what an agent changed and where it
went. Everything that travels takes `landingTiming` and starts from where it is drawn, so an interrupted move turns
around without a jump. A surface grows from where it lives: a float from its button, a popover from its trigger, a menu opened at the pointer from the pointer. A
key inside a list and a switch between palettes answer at once, with no motion.

| Token or helper | For |
|---|---|
| `fadeDuration` | Fades in and out, and the fade on a surface's entrance |
| `leaveDuration` | What leaves: a drawer closing, a toast, a float minimizing |
| `pageSlideDuration` | What travels: canvases, drawers opening, splits, folds, the tab pill |
| `FramePath.cardDuration` | A card moving between two places: a pane move, docking, Focus Mode |
| `FramePath.floatDuration` | A float opening, its touchdown included |
| `hoverIntent` | The delay before a tooltip or hover card shows |
| `hoverWarmth` | How long after a tooltip closes the next one still shows at once |
| `dragHold` | How long a dragged pane or tab is held over a tab chip or a workspace row before that tab or workspace shows |
| `Linger.ack`, `.readout`, `.notice`, `.toast` | How long a confirmation, a readout, a notice and a toast stay on screen |
| `Steps` | One pair of onboarding cards giving way to the next, in the direction of travel. The leading card goes first and the other follows. With Reduce Motion they fade in place |
| `Pickers.open` | One example picker taking another's place on its card |
| `springScaleFade` | Modals, popovers, standalone page floats and float removal |
| `floatFlight` | Window floats appearing or minimizing. Transforms the live card over the chrome without laying it out each frame. Scratch and tools travel from and to a compact origin above their visible toolbar button, or below it with the tab bar at the top. A helper's origin is just beyond the right edge of its own visible Agents row. The card arrives a little large and then sets down (`FramePath.touchdown`), and minimizes along a shallow curve. With no visible home it uses `springScaleFade`. A ready swap opens the incoming card as the old card recedes in place; a pending preflight does not hold the old card. |
| `fade` | Plain opacity changes, tooltips, the link preview, and find in the header |
| `crossfade` | A machine's empty state taking the place of its last closed workspace, a process chip swapping its mark when its program changes, find or scroll mode takes its header, or its link state changes; with `whenReduced`, a dissolve that stands in for movement |
| `MachineConnect` | A machine emblem's choreography: its rain, and the settle into its answer |
| `ease` | A hover fill or color change |
| `loop` | A back-and-forth that repeats until cancelled, like the update progress bar's sweep |
| `fold` | A sidebar section's rows closing under its caption on the landing curve, with no overshoot, as its chevron turns a quarter |
| `stretch` | The selection pill sliding between tabs, workspaces and segments. Its leading edge keeps pace with the canvas and its trailing edge follows a beat behind |
| `slideFill` | A row list's current fill sliding straight to the next row (`RowFillSlide`) |
| `slideSwap` | Switching tabs and workspaces, and the sidebar's list sliding sideways in tile order when it shows another machine (`SidebarListSlide`) |
| `Palette` | The workspace, agent and command pickers' visible rows rising in one after another as the card opens |
| `slideFade` | The collapsed sidebar's hover reveal and toasts arriving from and leaving to the window's trailing edge |
| `PaneSlide` | A same-tab move, layout arrangement or drop within the tiled layout, including placements by `zen`, and visible moves between the layout and a helper float in that tab. It also carries visible panes between the layout, drawers and Scratch, and a pane or drawer in and out of Focus Mode. A drawer that takes over from another panel in Focus Mode cuts in, because it has no place on screen to travel from. In an exchange both panes with visible start and end frames travel. A transfer replaces the drawer entrance or toolbar or sidebar flight. The panes travel for `FramePath.cardDuration`. Only the moving pane passes above its neighbors, swelling by `FramePath.overshoot` on the way. The live cards move without a fade or a change to layout or focus during the flight. Reduce Motion snaps to the new layout. A press or scroll settles the layout, and does not act on a pane that moved under the pointer. |
| `drawerSlide` | Drawers and docking the sidebar |
| `morph` | A folded toast growing out of its plate or sinking back into it |

A curve and a duration come from `Motion`: `easeOutTiming`, `landingTiming`, `loopDuration` and the
durations above. A site that stops or checks an animation goes through `Motion.cancel(_:keyPath:)` and
`Motion.isRunning(on:keyPath:)`, never a key string. Debounces, polls and timeouts are not motion; they stay with their owner.

## Components

`NumberStepper` puts a compact `FieldBox` between muted minus and plus `IconButton`s. The unit is a fixed suffix inside the box. A held button repeats at the
system key repeat rate. Buttons stop at the range limits. Plus and minus step from the typed value, which can fall
between steps. Plain Left and Right step the focused value; modified arrows and marked text remain text editing. The field keeps its Up, Down and Tab navigation.
The caller handles invalid input and unit conversions.

The Settings font preview draws text on a terminal background inset `s4` from the top and sides. The Font group keeps the same fill as other groups. Terminal text the chrome draws takes its font from `TerminalFont`: the configured family, then the bundled JetBrains Mono, with icons from the bundled Symbols Nerd Font. Both match the copies Ghostty embeds. The preview clips large sizes to keep the rows in place. It has no terminal surface or backend dependency.

Tokens live in `apps/macos/Sources/ZenTerm/Tokens/`, and shared components in `apps/macos/Sources/ZenTerm/UI/`.
Neither depends on a feature or on `App/`. The dev build's Component Gallery is the
catalog: it shows every shared component and its states.

A control's hover and eased fill come from `ControlView`, or from `ControlState` on a control that
cannot subclass it (`AppButton`). A control's right-click menu opens from `ControlView.onSecondaryClick`. A control never keeps its own tracking area. A control on that base
takes keyboard focus and its ring from it too.

A scroll area is a `FadingScrollView`. A vertical one draws a `ChromeScroller`: overlay style whatever the Mac's scroll bar setting, no track, and a capsule knob (`ChromeMetrics.Scroller`) that rests at `structural(.divider)`, widens to `ink(.faint)` under the pointer and takes `ink(.muted)` while dragged. AppKit fades it in on scroll and out after.

An onboarding step's content sits in a `StepPieceView`. A choice there is a `ListRow` in the Settings group
fill, and a shortcut line is a `StepShortcutRow`. An unbound shortcut's line hides. A list with no fixed length
scrolls above the note (`StepPieceView(scrolling:note:)`). A machine's state word takes the ink Settings gives it
(`Machine.State.ink(in:)`).

A row in a list is a `ListRow`: popover lists, menus, palettes (`SelectableRowView`), Settings lists, the Settings and sidebar nav (`NavRow`), and the sidebar's agent rows (`SidebarJumpRow`). A word about the row's state rides right after its title in muted caption ink (`ListRow.Content.titleSuffix`: the picker's Current); a control that belongs to the title follows that word (`ListRow.titleAccessory`); a `note` sits at the trailing edge. A keycap there sits as far from the trailing edge as from the top and bottom. A menu opened from a row or a button sits beside it; one opened from a view wider than a menu, such as a header or a terminal, opens at the pointer (`ListPopover.Placement.atPointer`) and fits its widest item, 180 pt at least and 320 pt at most. While a menu is open, a shortcut shown on an item runs that item and no other shortcut acts. A menu item that deletes something takes the `destructive` role for its title (`ListRow.Content.isDestructive`). A row's text lines up with its list's heading, and its fill bleeds `Spacing.controlInset` into the gutter: the Settings nav indents its heading, and a Settings list widens its stack (`SettingsDetail.listOutset`). In a persistent list (the sidebar, the Settings nav, a Settings list) and a palette, a `RowFillSlide` carries the current fill from the row that loses it to the row that gains it; hover, focus and a palette's cursor fill in place. The Settings nav keeps one highlight (`ListRow.focusStrengthensCurrent`): its current row takes `fill(.hover, over: .active)` while the nav holds keyboard focus and `fill(.active)` while focus is in the section, and it draws no focus fill of its own. A held arrow moves that mark in place, with no slide, and the section shows once the key lifts. Shortcuts waits for the selection to settle after an arrow release. Entering the detail or clicking the page bypasses that wait. When a list scrolls during a slide, the slide's start moves with it (`RowFillSlide.holdInViewport`), so the fill keeps its place on screen while the rows step under it. A sidebar title's ink says where it stands: `ink(.normal)` for what is current (the workspace or worktree you are in, the agent or helper on screen per `WindowController.shownSurface`), `.subtle` for what is here but not current, `.faint` for what is closed or unreachable. Muted ink is the sidebar's secondary text, never a title.

Every `PaletteOverlay` picker shares a shell with a search field. Its top stays pinned where it would center at full height, so only its bottom moves with the results. Visible rows slide up and right as they fade in on open. A key, a scroll or a fold ends that motion at once. Switching pickers has no motion: the next one takes the card's place in one frame. The command palette builds the rows in view first and the rest once it has drawn. A command palette or workspace picker row leads with a process chip (`ListRow.Leading.process`) in its group's purpose tint. A workspace picker row is in the Workspaces tint while open or an action, and muted (`ProcessIcon.closedWorkspace`, `closedWorktree`) while nothing has opened it. A workspace a query keeps only for its worktree takes `ink(.muted)`. A workspace with something to unfold has a quiet-link chevron after its name and Current, right while folded and down while unfolded (`AppButton.Arrow.folded`, `.unfolded`), in a `Height.control` square that is its click target. A `Spinner` takes that square until the first worktrees load, and after a failed read a warning chip sits left of the branch and its git status. The New Workspace shortcut sits on the row for the machine in focus, never in the bar. A row's detail (the picker's branch beside a workspace or a renamed worktree, the palette's category while a query filters out the headers) sits in muted ink just left of its shortcut. Every header but the list's first leaves `PaletteSectionHeader.sectionGap` above it. The bar names the selected row's Return action, then Show Worktrees or Hide Worktrees where Tab does that, or the agent picker's Close, never ↑↓ or esc. Every other action is in the menu. It ends with Actions where the row has more than its Return action: a `RowMenu` above the bar, inset `Spacing.s8` from the card's trailing edge, under the row's name. A click on Actions opens it there too, and a right-click on a row opens that row's menu at the pointer. The command palette's shortcut recorder opens above the bar at its own width. In Settings and the tool float form it opens beside its control.

Every terminal pane, drawer and float wears a `PaneHeader` (unless `pane-headers` is off): its process chip at `.small`, its name in `.medium` weight and its path, both in `ink(.muted)` wherever focus sits, a quiet line of context; then its controls as `IconButton`s at `Icon.xs`, resting in `ink(.muted)`. A drawer's header leads its controls with Hide Drawer, in its toolbar toggle's glyph. Scratch's leads with Move Pane to Tab Layout in `pip.exit`, then Hide Scratch in its toolbar toggle's glyph. A float pane's header leads with Dock Float in `pip.exit`. A tiled pane's leads with Move Pane to Float in `pip.enter` while the agent that started it runs. A tool float has neither. Scratch is named like any pane; a configured tool float is named by its float. A control that cannot act there hides, never left to fail with a toast: Back with no history, Focus Mode on a lone pane with no drawer open, and a split while in Focus Mode or on a pane too small to split. Dock Float and Move Pane to Tab Layout stay, and a refused press shows the command's toast. Every header shows its available controls, focused or not. A narrow header truncates the path from its front first, so the folder survives, then the name, then drops every control but close.

A page's path slot is its address pill (`PaneAddressField`): read-only in the header, `fill(.rest)` at rest, `fill(.hover)` under the pointer, and `fill(.active)` with a `focusRing` ring while its picker is open. It shows the short address (`AddressLabel`): the name, a site's host or a file's name, in `ink(.normal)` and the folder or path beside it in `ink(.faint)`. A site's pill leads with a lock or server glyph in `ink(.subtle)`, and a state word (Temp, Not Secure) follows the text in muted caption ink. A file's folder too long for the pill keeps its first folder and the name, with … between, when they fit. The filename takes the room when the first folder cannot fit. A title that is the file's name, or starts with it as an image's does, steps aside, and the pill leads the row. The title stops at `ControlWidth.paneTitleMax` and the pill fills the row up to the controls with a floor of `ControlWidth.paneAddressMin`. A narrowing header gives up the pill's empty space first, then a file's folders, then truncates the title down to `ControlWidth.paneTitleMin`, or a shorter title's whole width, then shrinks the pill down to `ControlWidth.paneAddressMin`. Next the title hides so the pill and controls stay intact, and last every control but close drops out. `zenterm-core`'s `pane_header_row` decides that order for both apps, and `AddressLabel.fitted` picks the form that fits. Clicking the pill opens an `AddressPicker` (`ListPopover` with a pinned input header) below the header, bounded to the header's width inset by `Spacing.s16` on each side up to `Modal.palette`, centered on the address pill within wider panes and inset by `Spacing.s16` in narrower panes. The input pre-fills and selects the full URL or path (empty with a placeholder on a blank pane) while listing This Pane (the page's history, newest first, with one row for the entries that share a title and a full URL or path), Open Pages (the pages in other tabs and workspaces), and Recent until typing starts. It reads as the palette does: a search row, `PaletteSectionHeader`s with no dividers, and a `HintFooter`. A row is the page's chip and title over its address (`ListRow.Content.subtitle`), which loses a path's middle or a site's end when the row is narrow. A page with no title of its own leads with its filename or its site's host. A row that leaves the pane carries `arrow.right` on its title line, and the footer says what Return does: Open here, Switch to Tab in the page's workspace, or Open in New Tab on the page's machine. Typing still matches the full path or URL. A Recent page that needs an offline machine (its file, its localhost, or a pane there) takes `ink(.faint)`, and the footer names the machine and its state word (Not Connected). Filtering updates rows in place so the input keeps focus, and zero matches collapse the list and footer, and Return loads what was typed. Nothing is highlighted until an arrow or the pointer picks a row.

Find takes the header's row: the chip turns to `ProcessIcon.find`, the name, path and controls step aside, and a flat `FindField` (no fill, edge or shadow) fills the row after the chip. A pane with headers off shows its header while find is open. The field's buttons match the header's (`Icon.xs`, resting in `ink(.muted)`), close is `escape`, not the pane's `xmark`, and the steppers are disabled while there is no match. A query wider than the field fades on the side its hidden text is on (`EdgeFade`).

A tiled pane's or drawer's header is the handle that moves it: a drag of the strip, its chip, its name or a terminal's path. Its buttons and a page's address pill keep their own presses. While the pane is dragged, it fades toward the background in place through a `PaneVeilView` at `paneVeil`, and a `PaneDropOverlay` marks the drop under the pointer in one of three shapes (`PaneDropMark`). An area inside a pane means that part of that pane: an edge is the half the dragged pane takes, and a swap is the whole pane, named in a label centered in `.small` medium `ink(.normal)`. An area is an accent `tint` at `badgeTint` with an accent edge at `Border.paneFocus`, shaped as a pane is (`CardCorners`). An `InsertionLine` means the pane goes in there: in the gap between two panes, as long as the divider they share, or along an edge of the layout, inside it. It has no label. A bar means a drawer (`DrawerDrop`): `DrawerDrop.barThickness` along the drawer's edge of the tab, drawn as an area is, whether the drawer is open, hidden or empty. Its label is a `ChromeTooltip` beside its middle: the drawer's name, after Swaps With while it holds a pane. A label beside a mark takes the mark's role (`ChromeTooltip.Tone`): an accent fill with `onAccent` text, or, refused, a `destructive` tint at `badgeTint` and edge with `ink(.normal)` text, and either takes a tab chip's corner (`Radius.control`). No area is drawn over the dragged pane. A drop with no room at `PaneFloor` keeps its shape in `destructive` and reads No Room, in the area or in a `ChromeTooltip` on the line. The panes hold still until the release. The header shows the open hand over what drags it, and the drag the closed hand. The marks and the dim fade through `Motion.fade`.

A tab chip and a nav workspace row are the handles that move a tab and a workspace. A closed workspace's row moves its worktrees. While a pane, a tab or a workspace is dragged, a `ChromeTooltip` follows the pointer (`DragTooltip`): the thing's process chip at `.small`, its title, and for a pane what its header shows after the name, centered below the pointer, with a tab chip's corner (`Radius.control`). A `NavDropOverlay` marks what lies under the pointer in the tab bar and the nav: a chip or row that takes the drop, a slot of `TabChip.minWidth` after the last chip for a new tab, or an `InsertionLine` where a reorder lands. A target that refuses it, as one on another machine does, keeps its shape in a `destructive` tint and edge. Chips and rows hold still until the release. A pane held over a chip or row for `Motion.dragHold` shows its tab or workspace, and a tab held over a row shows that workspace. A dragged workspace shows nothing else. A chip selects its tab on the release, and only when the press did not become a drag. The marks fade through `Motion.fade`.

A pane whose terminal will not survive a relaunch, or is out of reach, says so in the header (`PaneHeader.linkState`): the chip turns to a link chip and the name reads Disconnected, Reconnecting, Waiting or Not Connected, the path and controls staying. Its tooltip explains the state after `Motion.hoverIntent`. A pane with headers off shows its header for it, with no controls. Waiting fades the terminal below the header through a `PaneVeilView` at `paneVeil`, since the chrome cannot recolor a terminal's text. Find and scroll mode take the header over it. Scratch and tool floats never show it.

Scroll mode names itself in the header: the chip turns to `ProcessIcon.scrollMode`, the name reads Scroll mode and its readout (the cursor's position, a selection's count, a copy's confirmation) takes the path's place in its muted ink, in the `.digits` face; the controls stay. A pane with headers off keeps its header hidden. Find open over scroll mode keeps its own chip and field.

A dot is a `StateDot`: blocked reads `blocked`, done `done`, idle muted ink, live `accent`, warning (Keep Awake near its battery stop on the collapsed sidebar's toggle, and a critical update on its update button) `warning`, working `working`. It is never a ring. Under Reduce Motion a spinning `Spinner` shows a still dot in its role instead: working for an agent, live for loading. A sidebar workspace or worktree row shows a blocked or done dot in the Agents rows' trailing column, and its hover ＋ replaces it. An Agents row centers its chip, dot or spinner on the title's line, and its workspace line starts with the title's text (`ListRow.Content.leadingOnTitleLine`). A nested Agents row's chip starts where its parent's title does (`ListRow.Nesting.underTitle`), one step per level.

A boxed input (a text field, a text area, a picker) takes its rest fill and border from `FieldChrome`. A name edited in place (`InlineRenameField`, the collapsed sidebar's search) draws no box of its own: the tab, row or pill around it is the box.

A picker that reads as a label at rest takes the plain anchor (`PickerAnchor.Style.plain`), as the collapsed sidebar's workspace name does: no box or chevron, the mono caption face, clear at rest, `fill(.hover)` under the pointer and `fill(.active)` while its list is open. Its fill bleeds `PopoverPicker.plainBleed` past the text, so the text holds still. A list that names rows of different widths can widen its card to its widest row, capped (`ListPopover`'s `fitsRowsUpTo`).

A multi-select list is `CheckboxDropdown` rows, or `ListRow.Leading.checkbox` in a list of its own. The box leads the row, inset by the gap above and below it. Checked, it fills with the Solid chip's deepened accent under the white check; unchecked, it is an empty border in `ink(.muted)`. A `ListPopover` card pads its rows evenly on all four sides. A list in sections splits them with `ListPopover.Row.sectionDivider`, a `divider` rule; `separator` is the hairline between a menu's groups. Both cross the padding to the card's edges.

A boolean setting is a `ToggleSwitch`, never On/Off segments: off is a `fill(.active)` track with its knob in the control's ink, on is the accent track. A choice among named values is a `SegmentedControl`. A `ColorSwatchPicker` shows the visible named colors as dots and puts hidden colors behind More in a `ListPopover`. Every dot keeps a `swatchRing` edge; the selected dot adds a foreground ring. The picker is one Tab stop. Left and Right select a color as they move, with the visible dots first and the colors in More next. Return or Space opens More.

A form that opens beside the control that opened it, rather than in Settings, is a `PopoverForm` in `ListPopover.open(content:)`: a header with a trailing control, a status line, `SectionCaption` sections, and a checklist of `ListRow`s under the transient-list rules. Tab walks the header's control, each section's control, then the checklist.

A form or row's message line is a `FormErrorLabel`, in its destructive, warning or muted tone. A form that works in place leads the line with a `Spinner` while it runs (`FormMessageLine`). A connection a form edits sits in a `ConnectionBox`: a `fill(.rest)` box with its state word, its address in small mono, one muted `AppButton` that stacks its fill over the box's (`sitsOnFill`), and a message line that always holds the state's detail, progress, a result or a failure.

A centered message or an onboarding step's heading that wraps is a `BalancedLabel`: its lines come out of similar width, and it never truncates.

An `AppButton` link that returns to a list leads with a left arrow (`AppButton.Arrow.back`). A forward link
ends with an arrow: `.within` for a page in the app, `.outside` for the browser. A link that folds a list takes `.folded` or `.unfolded`. A link or button that starts a line in a text column sets
`alignsByTitle`, so its text lines up with the text around it and its padding stays a click target outside.

A mark on a rounded chip is an `IconBadge`: tinted by one role, or a process chip (see
[Process chips](#process-chips)).

A modal's title row is `ModalHeader` and its button row is `ModalActionBar`. A title has no icon or chip. A `FormCard` footer sits `FormCard.footerInset` from its rule and the card's edge. A keyboard-only card uses
`HintFooter` in its place: right aligned, each hint its Title Case label then its key. The shortcut recorder's hints sit left (`side: .leading`), and its input row runs their exact length. The shared hairline rule is `Divider`, whose `strength` picks the structural `.hairline` or the toolbar's `.divider`, and the shared muted "nothing here"
line is `EmptyStateLabel`.

## Extending the system

Ask before adding a role, a token, a tier or a primitive. A new role is derived in
`zenterm-core`'s `theme` module; a new token goes in its token file; a new primitive goes in
`UI/` and shows its states in the Component Gallery.

## Enforcement

`.swiftlint.yml` holds the rules `bin/lint` enforces. Each message says why.
