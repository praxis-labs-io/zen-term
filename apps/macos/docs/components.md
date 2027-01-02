# Mac components

Which Mac primitive to use for what, and the traps in each. The shared rules are in the [design system](../../../core/docs/design-system.md). Shared views live in `apps/macos/Sources/ZenTerm/UI/` and tokens in `apps/macos/Sources/ZenTerm/Tokens/`. Neither depends on a feature or on `App/`. A new primitive goes in `UI/` and shows its states in the Component Gallery, which the dev build's menu opens.

## Color, type and shape

- Chrome reads `Theme.current.chrome`. A terminal surface takes `TerminalSurfaceConfig(theme: .current)`, which adds the font. `ChromeTheme+Mac` turns the core's values into `NSColor`.
- A text field edits through `ChromeTextView`, which `HostWindow` vends as the field editor. A field calls `applyThemedEditor()` on a theme change.
- Fonts come from `ChromeType.font(_:weight:face:)`. Terminal text the chrome draws takes `TerminalFont`. `ChromeType.Showcase` is for onboarding and the update card and dialog only. `ChromeType.Reading` is for a rendered Markdown page only.
- A card's corners are concentric with the window's where it meets one. `CardCorners` decides each corner, and `CardOutlineView` draws what one layer radius cannot.
- A float gets its edge, shadow and fill from `CardChrome`. A shadow outside a see-through card is an `OutsideShadowView`.
- `StepCards`, `GlassLight`, `LitGlassView` and `LitGlassPalette` belong to onboarding's two cards. Nothing else uses lit glass but the sidebar's update card and the update dialog.
- A drawing proportion that is not chrome disables its rule at its line, with a one-line why.

## Motion

- `Motion`'s helpers check Reduce Motion themselves, except `drawerSlide`, whose callers do. Under Reduce Motion a completion runs synchronously, except `slideFade`'s, which still fades.
- Stop or check an animation with `Motion.cancel(_:keyPath:)` and `Motion.isRunning(on:keyPath:)`, never a key string.
- A press or a scroll during `PaneSlide` settles the layout. It does not act on a pane that moved under the pointer.

## Which component

| For | Use |
|---|---|
| A control with hover, focus and a ring | `ControlView`, or `ControlState` where it can't be a superclass. A control never keeps its own tracking area |
| A control's right-click menu | `ControlView.onSecondaryClick` |
| A button or a link | `AppButton`. A back link leads with its arrow. `.within` stays in the app and `.outside` opens the browser |
| A glyph button | `IconButton` |
| A row in any list, menu, palette or nav | `ListRow`, `SelectableRowView` in a palette, `NavRow` in a nav |
| The current row's fill moving between rows | `RowFillSlide` |
| A scroll area | `FadingScrollView`. A vertical one draws a `ChromeScroller` |
| A menu or a dropdown list | `ListPopover`. A row's own menu is a `RowMenu` |
| A picker with a search field | `PaletteOverlay` |
| A form beside the control that opened it | `PopoverForm` in `ListPopover.open(content:)` |
| A boxed input | `FieldChrome` for its fill and border. A name edited in place is an `InlineRenameField`, with no box |
| A boolean setting | `ToggleSwitch`, never On and Off segments |
| A choice among named values | `SegmentedControl` |
| Several choices at once | `CheckboxDropdown`, or `ListRow.Leading.checkbox` |
| A number | `NumberStepper` |
| A color | `ColorSwatchPicker` |
| A heading or a field caption | `SectionCaption` |
| A modal's title and buttons | `ModalHeader` and `ModalActionBar`. A keyboard-only card takes `HintFooter` |
| A rule between things | `Divider` |
| A message in a form or a row | `FormErrorLabel`, or `FormMessageLine` while the form works |
| A connection a form edits | `ConnectionBox` |
| An empty list with an Add action | `EmptyState`. With no action, `EmptyStateLabel` |
| A program, file or purpose chip | `IconBadge`, whose marks and colors live in `ProcessIcon` |
| An agent's or a tool's state | `StateDot`, or `Spinner` while it works |
| Centered text that wraps | `BalancedLabel` |
| A pane's, drawer's or float's header | `PaneHeader`, with `PaneAddressField` for a page's address |
| A find field | `FindField`, in the header's row |
| A fade over content behind something | `PaneVeilView` |
| Where a drag will land | `PaneDropOverlay` over panes, `NavDropOverlay` over tabs and the nav, `InsertionLine` for a slot |
| A tooltip | `ChromeTooltip`. `HoverCardView` for a card |

## Cards, forms and menus

- **A toast's words come from a factory on its owner,** never the call site. The Component Gallery draws from the same ones, so add a new toast there too.
- **Every confirm is a `ConfirmCard` with a `ConfirmPrompt`.** One that can't be undone starts with no button focused, so Return does nothing.
- **A failed save shows in the form, above its buttons,** never in a toast.
- **A panel over `PaletteOverlay` gives rows and nothing else.** The shell owns size, position, the search field and the empty state.
- **A `ShortcutRecorder` must end however its panel closes.** Every window shares it, and an armed one takes every key.
- **Every doing-nothing answer is a toast,** at most one of a kind in 3 seconds, because held keys repeat.
- **A message about the current state goes away when its cause does.**
- **A card, form or menu works without a mouse.**

## Traps

- **A terminal's text can't be recolored by the chrome.** Dim a pane with a veil over it.
- **A list that filters updates its rows in place,** so its input keeps focus.
- **While a menu is open, a shortcut shown on an item runs that item,** and no other shortcut acts.
- **Settings keeps one highlight.** Its nav sets `ListRow.focusStrengthensCurrent` and draws no focus fill of its own.
- **A narrow page header gives things up in an order** the core decides (`pane_header_row`), for both apps.
- **A link-state chip, find and scroll mode each take over the header's chip and name.** Find wins over scroll mode, and both win over a link state.
- **A field's `resignFirstResponder` never fires,** because the field editor is the responder. Use `controlTextDidEndEditing`.
- **Every `Spinner` steps on one shared clock.** A Core Animation loop redraws the window far more often.
- **Headers can be off** (`pane-headers`). Find and a link state still show one. Scroll mode does not.
