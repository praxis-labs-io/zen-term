# Swift and AppKit traps

What a linter and the type checker don't catch. Read the section for what you're changing. Testing has [its own page](testing.md). Add a trap when one bites: the rule and the symptom.

## Windows and modals

**A resizable window must set an explicit `contentMinSize`.** Without one, AppKit derives the size
range from content constraints, and a modal card sized as a fraction of its container collapses that
minimum, clamping the window small while the modal is up. `HostWindow.init` pins the floor.

**AppKit exposes no window corner radius, and it changes between macOS versions.** Anything flush to
the window edge reads ragged against a constant. `CUIWindowFrameLayer` draws the rounding as frame art,
so no layer carries it; the private `_cornerRadius` does, on both `NSWindow` and its theme frame.
`WindowCorner.radius` reads it once from a probe window, with a fallback for when that stops working.

## Event routing and the responder chain

**A nil-target menu action reaches the window delegate before the app delegate.** The chain is first
responder, its ancestors, the window, the window's delegate (`WindowController`, a plain
`NSObject`), `NSApp`, then `NSApp`'s delegate. Conditional routing belongs on the first responder that
is actually reached; a copy of the guard in `AppDelegate` never runs. `PaneCanvasController` and
`TabController` are plain `NSObject`, reached only through `WindowController`'s own dispatch.

**Never present a sheet inside `mouseDown`.** A `beginSheetModal(for:)` before the matching `mouseUp`
is silently dropped. Present from a control's action (fires on `mouseUp`) or defer a runloop turn.

**An unhandled `mouseUp` climbs the responder chain to the view around it.** A control that acts on
its press and leaves `mouseUp` to `super` hands the release to its superview, so a row that chooses on
release fires under a click on its own button. Choose only on a release whose press the view took
(`ListRow`).

**An unhandled `mouseDown` also reaches a sibling behind the view.** A card over a `BackdropView` that
leaves a press to `super` hands it to the backdrop, which dismisses. A card over a backdrop is a
`CardView`, which takes the press. The views in it still get their own.

**Some keys never reach `keyDown`, because key-equivalent dispatch takes them first.** Ctrl-Return
goes to a context-menu equivalent, Ctrl-/ is offered to the first view in the hierarchy (and beeps),
and a command key can arrive only through `doCommand(by:)`. `GhosttyHostView.performKeyEquivalent`
handles these as ported from ghostty: Ctrl-Return passes through, Ctrl-/ becomes Ctrl-_, every other
⌘/⌃ key is declined once by timestamp so a menu item still wins, and `doCommand`'s redispatch claims
it on the second pass. Event identity is a timestamp because an `NSEvent` reference does not survive
the round trip.

**With a text field focused, a bare Esc reaches `performKeyEquivalent` only after the field editor.**
The editor turns it into `cancelOperation:`, and an unclaimed one goes up to the window, whose key-equivalent
pass is what closes a `ModalShell`. In full screen `NSTextView` exits full screen instead of forwarding it.
`ChromeTextView.doCommand(by:)` offers Esc to the field's delegate, then the window's key equivalents,
before AppKit's default. A test sending Esc to `performKeyEquivalent` directly skips this path.

**A consumed `keyDown` leaves its `keyUp` behind.** `KeyInterceptor` matches only
`[.keyDown, .flagsChanged]`, so a consumed chord's release still reaches `GhosttyHostView`. An input
method and a composing key swallow presses the same way. The surface keeps a
ledger of what it sent (`reportedKeys`, `reportedModifierKeys`) and forwards only paired releases.
Record at the point of sending, never earlier.

**⌘ chords hide `keyUp` bugs: macOS withholds `keyUp` while Command is held.** Never conclude a key
path is sound from ⌘ chords or from the default keymap. A user keybind moves its action, so what the
chrome claims depends on the user's config.

**Focus-loss cleanup must match what libghostty retires, and only on the transition.** Its focus
callback returns early when focus has not moved, and it releases only its single pressed key plus
modifiers. A clear above `GhosttySurface.syncFocus`'s dedupe, or a clear of every held key, strands or
over-clears releases. A surface already unfocused retires nothing on resign, so it sends its own
(`releaseHeldModifiers`).

**Never send `setFocused(false)` between two focuses in the same turn.** libghostty cancels the cursor
blink timer asynchronously, so a true arriving within about a millisecond of the false skips the restart
and the cancel then lands: a filled cursor that never blinks. After `focus()`, let `syncWindowFocus` send
the settled value once rather than re-applying a gate flag the resync has not updated yet.

**A tracking area is geometric: z-order and hit-testing do not gate it.** A view under an opaque
sibling still gets `mouseEntered`, so a hover feature suppressed by "something covers it" has to test
that state explicitly, or a covered `IconButton` still pops its tooltip. Hide the view
(`SidebarEdgeReveal`) or suppress it (`HoverSuppressing`, which every `ControlView` and `AppButton` adopts).

**`SidebarView.setHoverCovered` clamps at zero going down, not going up.** A stray decrement is
harmless, a stray increment suppresses sidebar hover for the rest of the session with nothing to clear
it. Both call sites are balanced today, and a third has to be.

**A row that scrolls or re-lays out under a still pointer gets hover.** That is not the person pointing,
and typing has usually hidden the pointer anyway, so a hover there either lights a row under nothing or
fights the arrow keys for a list's selection. Every `ControlState` holds hover suppressed from a
`keyDown` until the pointer moves (`PointerRest`, fed by `KeyInterceptor.route`, which sees every key
before a chord or mode consumes it). A mouse drifts by fractions of a point on its own, so a move counts
only past a small distance from where the pointer first rested. The control tracking area carries
`.mouseMoved`, because a pointer resting inside a control ends its rest without crossing an edge.

**AppKit drops `mouseEntered` when the pointer arrives inside the window's own resize band.** A view
tracking the window edge therefore never arms for a pointer that came in from outside the window, which
is exactly how a person reaches an edge. Arm on `mouseMoved` as well as on enter.

**Keypad Enter is not CR and not a bare key.** It carries `.numericPad` and `.function` and types
ETX. Match keyCode 76 beside Return's 36, as `KeyboardFocus` and `SearchController` do.

**A synthesized mouse event cannot carry a button number.** `NSEvent.mouseEvent` always reports 0.
Drive an `.otherMouseDown` through the window to prove the override runs, and test the button mapping
as a pure function. `ModifierFlags(rawValue:)` does keep raw bits, so a synthesized `flagsChanged`
without the device-specific side flags skips every side check silently.

**Tracking enter/exit is not symmetric across app activation.** A `.activeInActiveApp` area
synthesizes `mouseExited` at deactivation but no `mouseEntered` at reactivation until the pointer
moves. State pushed on exit needs its own `didBecomeActiveNotification` restore.

**A tracking area is geometric and ignores whatever is painted over it.** A sibling view covering a
pane generates no `mouseExited`, so the view underneath keeps taking `mouseMoved` and keeps reporting
while the person points at something else. Occlusion is a hit test, not an event: gate on
`window?.contentView?.hitTest(_:) === self`, the routing `mouseDown` already gets. A drag has to be
exempt, since AppKit sends it to the view its press landed on wherever the pointer travels, but the
exemption is per-view ownership paired with live button state, never `NSEvent.pressedMouseButtons`
alone. Tracking delivers `mouseEntered` while a button is down, so a drag inside one view unlocks a
global exemption for every covered view in the window, and ownership without the button state
survives a release the view never saw.

**A cursor rect is not blind the same way.** A sibling's rect does win over the view beneath it, so a
view that covers another only has to claim its own, as `BackdropView` and a `ListPopover` card do. Nothing has to tell it a
cover went up. The other `resetCursorRects` overrides in the chrome are each a child over its own
parent, so they do not answer this on their own.

**To prove an `NSView` override exists, let the responder chain answer.** Default `flagsChanged` and
`otherMouse*` forward to `nextResponder`, so a recording superview counts exactly the events the view
failed to handle. That catches a missing override, which no behavior assertion can.

## Scroll views

**`NSScrollView.contentInsets` is scrollable range, not padding.** A nonzero left/right inset makes
the clip pan sideways by that amount even when the document exactly fits. Use insets only on an axis
meant to scroll; get edge padding from the row content's own insets.

## Auto Layout, resize, and text sizing

**A width-responsive relayout keys off a frame-change notification, not a descendant's `bounds` in
`layout()`.** Descendants get their new frame after the ancestor's `layout()` returns, so the read is
one resize stale. Tests miss it because `layoutSubtreeIfNeeded()` flushes the whole subtree. Use
`postsFrameChangedNotifications` and `NSView.frameDidChangeNotification` on the view itself.

**Constraints swapped from a frame change apply one layout pass late.** The pass that set the frame
has already sized the ancestors, so a reflow keyed off the new width leaves the view's height one resize
stale. Set `needsUpdateConstraints` there and swap the constraints in `updateConstraints()`, as
`GallerySamples` does.

**`layout()` cannot read a descendant's frame at all.** Anything deeper than direct subviews still
holds the previous pass's frame. Read it at draw time and have `layout()` only set
`needsDisplay = true`, as `PanelHostView`'s padding ring does.

**An attributed value carries its own line behavior.** Once a label shows an attributed string, its
`lineBreakMode`, `alignment` and `font` stop applying, and the default paragraph style wraps: a
truncating label starts wrapping, or a one-line label silently drops words. Put a paragraph style and
font on every run and set `maximumNumberOfLines = 1` as a backstop. Assert the paragraph style, not
the frame width: the frame can be right while the drawing is wrong.

**Anything driven from `setFrameSize` sees every intermediate frame the solver passes through.**
Pushing those into libghostty rewrapped scrollback into one or two columns and destroyed history.
`GhosttyHostView.scheduleSizePush` queues the push to the end of the runloop turn, re-reads guards
(`setSizeSyncSuspended`) when it runs, and skips sizes under 1px.

**A label sized to its exact glyph advances truncates to `…`.** Labels inset their text, so pad a
content-fit width or measure with the label's own attributes and pad. A kerned label's `intrinsicContentSize.width` also
runs under `cell.cellSize.width`, so size a chip from `cellSize`.

**Measure a wrapping label's text width from its alignment rect.** A wrapping `NSTextField` is about
2pt wider per side than its usable text width; read it with `alignmentRect(forFrame:)`. An
`NSTextView` adds 5pt `lineFragmentPadding` per end; `TextAreaBox` sets it to 0.

**A non-truncating label holds its container, and the window, open.** High compression resistance
makes its intrinsic width a floor that can stop the window reaching `contentMinSize`. Give it a
truncating `lineBreakMode` and lower horizontal compression resistance on the label itself; setting it
on the enclosing stack is not enough. A Settings row's text comes from `SettingsDetail.rowLabel`,
which does both.

**Two optional constraints at the same priority have no stable winner.** A relayout can pick either
solution and the layout jumps. Order them strictly (for example 251 over 250), both below the window
sizing constraints.

**A view with no `intrinsicContentSize` cannot resist stretching.** Hugging and compression priorities
attach only on an axis with an intrinsic value, so on a `noIntrinsicMetric` view they are no-ops and a
`.fill` stack stretches it (`KeycapView` became a wide pill). Report the width its constraints produce
and invalidate when content changes.

**In an `NSStackView`, name the view that absorbs slack.** `.fill` grows the lowest-hugging view, and
a leading/trailing cross-axis stretches every row to the widest child. Give fixed-size views a real
width, make the one flexible view the lowest-hugging, and use `setCustomSpacing(_:after:)` rather than
padding a view.

**An `NSStackView` has no cross-axis fill.** It rejects `.width` or `.height` as an `alignment` without
an error and falls to `.notAnAttribute`, which hugs each child to its content and pushes it to the
trailing edge. To fill the cross axis, pin the child's `widthAnchor` (or `heightAnchor`) to the stack's.

**`ChromeTextView` is TextKit 1 on purpose.** `NSTextView()` and the window's
default field editor are TextKit 2, which ignores `selectedTextAttributes` once the view loses focus or
its window stops being key and paints the system's appearance-driven gray, with no API to change it.
`ChromeTextView` is TextKit 1, whose layout manager swaps that fill in `fillBackgroundRectArray`, and
it must `setFill()` the replacement before calling super, which fills with the current color, not
`color`. `HostWindow` vends one as the field editor for every `NSTextField`, selectable labels included.
An `NSSecureTextField` keeps AppKit's own `NSSecureTextView` instead. While it edits, that editor is the
window's first responder but not the field's `currentEditor()`, and the field's `stringValue` stays stale,
so read focus and text from the first responder whose delegate is the field, as `FieldBox` does.

## Layers and shadows

**Static shadows go on `NSView.shadow`, not `layer.shadowOpacity`.** Inserting a subtree re-realizes
backing layers and resyncs `layer.shadowOpacity` from `NSView.shadow == nil`, so a pre-mount layer
shadow disappears. Direct `layer.shadow*` writes are safe only after insertion.

**A borderless `NSButton` can composite its title over a custom `updateLayer()` face.** When the face
draws the label, set `imagePosition = .imageOnly` after each title change and name the action for accessibility. Otherwise
the native title stays put while the drawn one moves.

**A resting turn goes on `sublayerTransform`, not a backing layer's `transform`.** AppKit sets a
layer-backed view's `layer.transform` back to identity whenever it moves the view's frame, and Auto Layout
undoes `frameCenterRotation` the same way. `Motion.fold` turns the chevron's sublayers this way, and its
fill stays put.

**A tilted layer can intersect its siblings.** For a flat face at z = 0, `BrandIcon` clears
`m23` after its turn about x to keep the perspective projection without crossing the background
plane. A turn about y needs `m13` cleared too. Check the result with `CARenderer` on Metal:
`CALayer.render(in:)` can miss the seam.

**A drop shadow cannot be made outside-only by reshaping `shadowPath`.** Core Animation fills the
path, so a ring path ramps the glow up outward. Clip to outside the card at draw time, set the shadow,
fill the card path at full alpha. A context shadow takes its alpha from the fill, so a translucent fill
multiplies into the shadow color and the shadow all but vanishes. `OutsideShadowView` does this.

**`CGContext` blur and `CALayer.shadowRadius` use different scales.** A context blur of 28 tracks a
layer radius of 14. Measure alpha profiles when converting one to the other.

**A translucent terminal layer cannot rely on top-left content gravity.** libghostty pins its drawable
top-left, which is invisible only while the layer is opaque. Below `background-alpha` 1 the uncovered
region shows as a hard-edged see-through block during resize. `GhosttySurface` switches
`contentsGravity` to `.resize` when translucent.

**A `CALayer` border with no `borderColor` draws opaque black.** Give a ringed sublayer `.clear`
at creation, never nil, and write its color changes inside a `CATransaction` with actions disabled,
or the ring fades in on its implicit animation.

**A layer-hosting view owns its own `contentsScale`.** AppKit syncs scale only for layer-backed views,
and `GhosttyCanvasView`, the view libghostty draws into, is layer-hosting. Set it in `viewDidChangeBackingProperties` inside a
`CATransaction` with actions disabled, and also observe `NSWindow.didChangeScreenNotification`,
re-running on the next turn because `backingScaleFactor` is not updated when it lands.

**A view that draws with `CAMetalLayer` keeps its superview while it animates.** Moving it to another
superview can hold the drawables it already presented, so a later `nextDrawable` blocks the main thread
until its one-second timeout. `ShowcaseWindow` pins the departing view to the window where it is, and
puts the next screen over it.

## Motion and transitions

**A transition that mounts two views has to order them.** `pinCanvas` mounts canvases at the back, so
the arriving canvas landed under the opaque outgoing one and the animation ran invisibly. Order the
pair explicitly.

**Under Reduce Motion a `Motion` completion runs synchronously**, except where a fade stands in for
movement (`slideFade`). A caller whose remaining work sits
after the call sees completion work run first.
A call that may or may not animate should report which, and let the caller sequence it.

**A card that travels over window chrome needs a window-wide host.** Clearing a canvas-sized
host's clipping does not put its layers above sibling chrome. Keep the card and backdrop pinned
to the canvas guide, and let hit testing pass through outside it.

**Every completion that waits on Core Animation goes through `Motion.landing`.** Wrap the block before
handing it to `CATransaction.setCompletionBlock` or `runAnimationGroup`'s `completionHandler`. A window
test holds what passes through it until `landings.land()`, so a completion set directly fires on Core
Animation's clock and the test waits on real time again. A completion a call runs inline, as under
Reduce Motion, never passes through it.

**An entrance starts in `viewWillDraw`, not `viewDidMoveToWindow`.** AppKit attaches a new view's layers on
the way to its first draw, after `viewDidMoveToWindow`. An animation added to a layer with no superlayer can
be dropped before it shows. Check `layer?.superlayer` first, and set `needsDisplay` on the way in.

## Config read once, then frozen

**A config value read at construction and stored never re-applies on `.configDidChange`.** The
setting looks broken until relaunch, and parse tests cannot see it. Watch for a default argument
(`gutter: CGFloat = ChromeMetrics.panelGap`), a presenter pinned at `init`, and a rebuild that replays
a snapshot: **a rebuild is not a re-read**, so store a closure and re-resolve.

**A `lazy var` cannot be touched from a config observer without constructing it.** Hold it as an
explicit optional and re-point only when non-nil.

## Theme recolor

**`reapplyTheme` recolors only.** A view that reads the keymap or terminal behavior needs
`reapplyKeymap` or `reapplyTerminalBehavior` wired from a config observer.

**A view held out of the hierarchy misses the theme walk.** `reapplyThemeTree()` reaches subviews
only, so a child a parent keeps but removes (a placeholder swapped for a list, a rail swapped for a
field, a progress bar out of its card) comes back in the old theme. Recolor it where the parent
re-attaches it, or build it fresh each time.

## Process-global state

**Release process-global macOS state on focus and app-active changes, not surface teardown.** Hidden
surfaces are detached without `terminate(by:)`, so secure keyboard entry tied to teardown stays engaged
and blocks input system-wide. Scope it to the focused surface and `didResignActive`/`didBecomeActive`.

**A `DispatchGroup` drain reports done before work has started.** Empty means nothing in flight, not
nothing pending. Wait on the condition you care about (the session ledger emptying), and hold the
group across any claim-then-enter gap.

**Wait for the event, not a guessed duration.** Session leaders are the app's direct children, so
`DispatchSource.makeProcessSource(identifier:eventMask: .exit)` names the moment. Arming against an
exited, unreaped child still fires. Treat a fire as a prompt to re-check.

## Carbon and the main thread

**Every TIS call is main-thread-only, and violating it exits with code 6, no crash report, no stderr.**
It is reachable from config: parsing the general config assembles the keymap, which asks
`KeyboardLayout.canType`. So `ConfigLoader.loadConfig`, and every reload, is main-thread-only.
`swift test` does not catch it, because TIS answers off-main in xctest. Check such changes in the
running app, and do not trust the last log line or an empty `DiagnosticReports` as evidence.

**The chrome is main-actor by default.** `ZenTerm`, `ZenTermMain` and `ZenTermTests` set
`.defaultIsolation(MainActor.self)`, so a type, protocol, nested type or extension member there is
main-actor isolated with no annotation. Code that runs off main opts out with `nonisolated`: on the
type when all of it does (`WorktreeStore`, `GitRepo`, `LayoutDocument`), on the member when part of
it does (`CloseWarning.drawerName`). A type nested in a `nonisolated` type is nonisolated. An
extension of one is not, so mark it `nonisolated extension`.

**`loadConfig`, `loadAppTheme` and `AppConfig.reload` never become `nonisolated`.** `ZenTerm`
compiles in Swift 5 mode, where a main-actor call from inside a `@Sendable` closure builds.
Swift 6 language mode makes it an error.

**The gate misses an isolation violation that prints no warning.** `bin/check-warnings` fails on
every compiler warning, and Swift 5 mode prints one for a name that says `@MainActor`. It prints
nothing when the name is main-actor through the target's default or a superclass such as `NSView`.

**A `nonisolated` async function runs on its caller's actor.** Every target turns on
`NonisolatedNonsendingByDefault`. Mark the function `@concurrent` to run it off the caller, which is
how CPU and blocking work leaves main (`LayoutRecorder.encoded`, `ServerConnection.document`).

**A task inside a stored closure can lack the main actor.** A closure in a property initializer
can start a task with no actor even in a main-actor target. If it awaits `@concurrent` work and
calls back into AppKit, use `Task { @MainActor in ... }` so the callback runs on main.

**A deinit that reads main-actor state is `isolated deinit`.** On a main-actor class it compiles at
the macOS 15.0 floor. From 15.4 the runtime runs it on main. Before 15.4 it runs inline when the last
release is on the main thread, and in a main-actor task otherwise.

**A `DispatchWorkItem` erases isolation, so the TIS sites guard at runtime.**
`KeyboardLayout.glyphsByKeyCode` and `TerminalKit.KeyboardLayout.id` call
`MainActor.preconditionIsolated()` before the Carbon call, turning a silent exit into a crash report.

**Isolation is erased across a function value.** Annotate the parameter
(`canType: @MainActor (KeyChord) -> Bool`) and the entry point, not only the leaf.

**A function reference loses the main actor where a closure keeps it.** In a type isolated only by
the default, `rows.map(Self.line)` warns and `rows.map { Self.line($0) }` does not. An explicit
`@MainActor` on the referenced function also clears it, which is why a few annotations stay.

**At a callback boundary, `MainActor.assumeIsolated` beats a hop.** `addObserver(queue: .main)` blocks
and main-runloop timers always land on main; a `DispatchQueue.main.async` hop changes timing.

**`GeneralConfig.current` and `Theme.current` are not lazy.** A lazy static runs its initializer on
whichever thread touches it first. Both hold the built-in default until `AppConfig.loadAtLaunch()`.

**`UCKeyTranslate` takes the old Carbon modifier byte**, `(shiftKey >> 8) & 0xFF`, not
`NSEvent.ModifierFlags`. It returns control characters for arrows and Return;
`KeyboardLayout.glyphsByKeyCode` drops anything below 0x20 and 0x7F.
