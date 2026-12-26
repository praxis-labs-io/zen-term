# Settings redesign

Settings holds seven pages of loose rows. Actions scroll away with the rows, every number is a bare field, and agents
sit inside General. This epic groups the rows, pins each page's actions, gives each value a control that fits it, and
adds Agents and Support pages.

The work is tracked in the Linear project Settings redesign (P-ZEN-119). The boards are T1 to T16 on the Settings
redesign page of the ZenTerm Designs canvas. The S boards on that page are an earlier set, used only for the search
field, also shown on T15 and T16. A board is a sketch. The app's components and tokens win over it, and so does the
copy in the code where a board is older.

## Out of scope

- New settings, or a change to a config key or its stored format.
- Resizing the card. It stays 640 by 440.

## Frame

- A page is a title, a scroll area and a footer. Only the middle scrolls.
- `SettingsSection` provides its footer. `SettingsOverlay` draws the title and footer once for every page.
- The footer holds the page's actions: reset at the left on a settings page, Add at the right on a list page. A short
  hint may sit opposite. "Defaults restored." replaces the hint after a reset.
- The nav leads each row with an outline symbol. The current page's symbol takes the accent.
- The nav lists Appearance, General, Agents, Terminal, Shortcuts, then Machines, Workspaces, Tools, then Support.
  The nav uses the theme background, one surface below the raised detail page.
  The Settings caption and page title share a vertical center.
  The gaps before Machines and Support are smaller than the main sidebar section gap. No rules separate the groups.
  The version sits at the foot.
- `WindowFormsCoordinator` and `WindowController` are in `bin/oversized-types.txt`. A ticket that needs room there moves
  code out first.

## Grouped rows

- A group is a `SectionCaption` over a filled box with no border and no dividers.
- The box takes a new named fill token, lighter than `fill(.rest)`, so a control's own rest fill still shows on it. The
  boards draw it at about 0.035.
- Settings rows are at least 40 pt tall. `LayoutRow` is also used by onboarding, which keeps its height.

## Toggle

An on toggle keeps `onAccent` for the knob. It picks the theme background or foreground for contrast against the track.

## New controls

### Number stepper

Minus, a compact field with the unit inside, plus. It takes a range, a step and a unit. The value can be typed, and a typed value may
fall between steps. Plain Left and Right step the focused value, while modified arrows remain text editing. The field keeps Tab
navigation. The control knows nothing about percent: Settings converts a stored fraction to a percent and back.

### Color swatches

The accent row shows six theme hues. More holds bright hues, black and white. The theme's accent is selected
when there is no override. Choosing that color clears the override. Left and Right select colors in display order.

## Pages

### Appearance

Accent color is the swatch picker, icon style is a `SegmentedControl`, and the six number rows are steppers. Backdrop
alpha and the drawer sizes show as percent. Toolbar buttons moves into the Window group.

### Agents

Each integration has its own group, with its brand mark on the setup row and Update as the primary action.
Programs and Attention follow. Reset covers the settings and never installs or removes an integration.

### Terminal and General

An inset preview sits at the top of the Font box. The chrome draws it as text in the terminal's font and theme colors, with
no terminal surface behind it. Number rows on both pages become steppers.

### Shortcuts navigation

An arrow crossing Shortcuts moves the selection without building the page. A click or entry into the detail
opens it without waiting. The first viewport and rows with diagnostics get their controls on mount. Scrolling
and keyboard traversal prepare further controls as needed.

### Shortcut clashes

Today a taken shortcut is refused. The bubble instead names the command that has it, and Return takes it. Both changes go
in one config write. Menu shortcuts and shortcuts the config can't hold are still refused. The tool float form keeps
refusing. Settings and the command palette share the recorder, so both change.

### List pages

Machines, Workspaces and Tools show plain names without counts in the nav and header.
Each item has its own rounded fill, separated from the next by `s6`. Focus and hover cover the whole row.
The lists share keyboard movement and reordering. A machine's state is a colored
word with no dot. Rows keep their cards through the list change. The editor tickets move them into Settings.

### Empty lists

One shared empty state sits centered between the page title and footer without a group fill. A large `IconBadge`
leads the title and sentence. The pinned footer keeps a hint on the left and the single primary
Add action on the right, in the same place as on a populated page.

### Support

Report an Issue becomes a page and its modal is deleted. Typed text is kept while the person visits other pages. Closing
Settings with text in the form asks before discarding it. The fields span the page. Environment has its own box.
Open on GitHub is disabled until both fields contain non-whitespace text.

### Reset

A page's reset asks first through `ConfirmCard`, over Settings. Board T3 draws a popover, but the app has one way to
confirm and this uses it.

## Editing inside Settings

Boards T11 to T14 show the editors. A list row opens the editor in the 452 pt page. Add Workspace and Add Tool Float
use that page too. Entry points outside Settings keep their cards and share the form and validation with the page.
Add Machine runs setup in the page. Connection actions stay at the right edge of the state row during login. Login progress,
questions, errors and retry stay inside the connection box, with the name draft in place. A fast result waits
until the login message has been visible for `Motion.Linger.ack`. A question or cancellation never waits.
Confirmations replace the footer actions, except for Reset,
which keeps its dialog.

- The pinned header is a single Back to Machines, Back to Workspaces or Back to Tools link with a left arrow.
  No chip or editor title. Stack fields to fit the page and scroll the body, including the workspace tab
  layout, environment and copy list. The workspace tab notice and Undo sit above the footer buttons.
- Save is primary at the right, with Cancel beside it. An existing entry keeps Remove (machine) or Delete (workspace
  or tool) and its confirmation at the left. A successful save returns to the list. A failed save keeps the draft.
- Back, Escape, a nav change, search and closing Settings (including a click outside) ask before discarding a changed
  draft. Cancel in the confirmation keeps the draft and focus. The editor's own Cancel abandons the edit.

## Search

Search sits at the top of the nav. Find focuses it. Each page
lists its rows, and `SettingsLanding` reads the same list, so a key's page is written once.

Results take the page's place. Text stays plain. Return or Down in Search focuses the first result with a row fill. Return on a result opens it. Direct page and Add matches precede incidental shortcut and group matches.
List page names appear once. Add opens the editor; a shortcut result focuses the command in Shortcuts.
Page titles, section captions and row text share one leading edge. Group fills extend into the gutter. Escape clears the search before it closes Settings. T15 and T16 show results and no match. Neither has page actions.
Search comes last because the Agents page and the shared list change which rows a page has.

## Tickets

Each ticket's done-when lines are in Linear.

| Wave | Ticket | Change | Waits on |
| --- | --- | --- | --- |
| 1 | ZEN-1486 | Number stepper | |
| 1 | ZEN-1487 | Color swatch picker | |
| 1 | ZEN-1488 | Page title, pinned footer, nav icons | |
| 1 | ZEN-1489 | Take a shortcut another command uses | |
| 3 | ZEN-1515 | Keep navigation responsive across Shortcuts | ZEN-1514 |
| 2 | ZEN-1490 | Grouped rows | ZEN-1488 |
| 3 | ZEN-1491 | Ask before a reset | ZEN-1488 |
| 3 | ZEN-1492 | Support page | ZEN-1490 |
| 3 | ZEN-1494 | Appearance controls | ZEN-1486, ZEN-1487, ZEN-1490 |
| 3 | ZEN-1495 | Agents page | ZEN-1490 |
| 3 | ZEN-1514 | Group density, number fields, Agents, font preview and Support | ZEN-1494, ZEN-1495, ZEN-1496, ZEN-1492 |
| 3 | ZEN-1496 | Font preview and steppers | ZEN-1486, ZEN-1490 |
| 3 | ZEN-1497 | List pages | ZEN-1490 |
| 3 | ZEN-1498 | Empty lists | ZEN-1497 |
| 4 | ZEN-1493 | Editor designs and build tickets | ZEN-1497 |
| 4 | ZEN-1509 | Shared editor navigation and machine page | ZEN-1493, ZEN-1497 |
| 4 | ZEN-1510 | Workspace editor | ZEN-1509 |
| 4 | ZEN-1511 | Tool float editor | ZEN-1509 |
| 5 | ZEN-691 | Row list for search | ZEN-1495, ZEN-1497 |
| 5 | ZEN-682 | Search, results board first | ZEN-691 |
