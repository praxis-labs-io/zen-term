# Smooth scrolling: move terminal text by the pixel

The goal is terminal panes that scroll like a browser page. Text follows the fingers, stops anywhere, runs past the end and settles back. Today every pane moves by whole rows.

**Paused on 2027-01-01, after a prototype.** Scrollback works in it, and Drew tried it in a dev build and liked the feel. Programs that do their own scrolling, such as Claude Code in fullscreen mode, still move by whole rows. The [house move](house-move.md) pauses new Mac features, so ticket 2 waits for that to lift. Ticket 1 is a fix and can go first.

The prototype is `f58e849cd` on the branch `prototype/smooth-scroll`. Numbers marked **measured** come from that commit, on one Mac with a 60 Hz display, using synthetic trackpad events.

## What is wrong today

- **Ghostty moves by whole rows.** It adds up scroll movement until it has a row, then jumps. **Verified** in `scrollCallback`.
- **Ghostty loses movement.** At each jump it drops the leftover part of a row. A 600 pt swipe at 10 pt per event moves 20 rows where it should move 26. **Calculated** for a 34 px row.
- **Text trails the fingers.** The Mac app passes points where Ghostty expects pixels. On a Retina display at the default scroll speed, text moves 0.75 times as far as the fingers.

## Who owns the wheel

| On screen | Who scrolls | In the prototype |
| --- | --- | --- |
| A shell and its scrollback | ZenTerm | By the pixel, past the ends and back |
| A program on the alternate screen, or one that asks for mouse reports | The program | By whole rows, with no movement lost |

Ticket 3 is about the second row.

## Decisions

Built in the prototype:

- **libghostty holds the position.** It is a whole row plus a fraction of a row. The app reads it on every event and keeps no copy. Anything else that moves the viewport drops the fraction, so output, jumps and trims need no syncing.
- **Ghostty draws the grid shifted by the fraction,** rounded to a whole pixel so text stays sharp. It captures two extra rows below the view to fill the gap. Ghostty 1.4.0 can already capture them, but its renderer does not use them.
- **The physics is ours, fitted to AppKit's curves.** A hidden `NSScrollView` was the first plan. With responsive scrolling on, forwarded gestures moved nothing. With it off, the coast was ignored.
- **macOS supplies the coast.** Its momentum events move the text. A display link runs only for the settle and the mouse wheel's glide.
- **Keys still jump.** Only the trackpad and the mouse wheel move by the pixel.
- **Reduce Motion turns off the wheel's glide.**

Proposed, and not yet accepted:

- **Fullscreen programs keep today's speed scale.** They get the lost movement back and nothing more. The prototype also changed points to pixels for them, which adds a third.

  | 600 pt swipe | Today | Proposed | Prototype |
  | --- | --- | --- | --- |
  | 4 pt per event | 25 rows | 26 | 35 |
  | 10 pt per event | 20 rows | 26 | 35 |
  | 25 pt per event | 24 rows | 26 | 35 |

  These are **calculated**. The prototype's 35 rows at 10 pt per event is also **measured**.
- **A pane with nothing to scroll does not stretch.** In the prototype a 400 pt drag pulls an empty pane 29 pt, **measured**.

## The model

Offsets are points from the top of the scrollback. `limit` is the lowest position, and `d` is the height of the view.

| Input | What happens |
| --- | --- |
| Fingers drag | Text moves as far as the fingers, at the default scroll speed |
| Fingers drag past an end | The stretch is `p × d / (d + p)`, where `p` is 0.075 times the distance past the end |
| Fingers lift while stretched | The stretch settles as `stretch × e^(−12.5t)` |
| The coast reaches an end | The text overshoots once, as `v × t × 0.31 × e^(−12.5t)`, and the rest of the coast is dropped |
| A mouse wheel notch | Three rows, easing out with a time constant of 0.055 s |
| A finger rests on the trackpad | All movement stops |

The stretch and settle constants were sampled from AppKit on macOS 27. The wheel's two numbers were picked by hand.

### The calls into libghostty

```c
typedef struct {
  uint64_t total;
  uint64_t top;
  uint64_t len;
  double shift;
} ghostty_surface_scroll_s;

bool ghostty_surface_scroll_position(ghostty_surface_t, ghostty_surface_scroll_s*);
void ghostty_surface_scroll_to(ghostty_surface_t, double rows, bool from_bottom);
```

All four fields are in rows. `shift` is negative past the top and above 0 past the bottom. The first call returns false while the program owns the wheel, and the second does nothing then.

### Where each part goes

| Part | Place |
| --- | --- |
| The position, the shifted drawing and hit tests | Ghostty. The prototype has them as two patches, and no build applies patches now, so each becomes a commit in [`zen-ghostty`](https://github.com/praxis-labs-io/zen-ghostty) |
| `ScrollPhysics`, the curves as pure math | `TerminalKit`, with unit tests |
| `ScrollbackScroller`, which turns events into positions | `TerminalKit` |
| The cursor trail and the scroll mode cursor, which follow the shift | `ZenTerm`, through `TerminalCursor` and `cellMetrics` |

## What the prototype showed

| Check | Result, **measured** |
| --- | --- |
| Text between rows against text on whole rows | No pixel differs at three fractions |
| A 144 pt drag | Moves the text 144 pt |
| A flick in a 1430×993 pt pane | 60 fps, longest gap between frames 27 ms |
| A drag during heavy output | 59.9 fps, against 60.2 for whole rows. Slowest scroll call 0.15 ms |
| Overshoot after a flick | Peaks at about 23 pt and settles in about a third of a second |

**Unknown:**

- Frame rate on a 120 Hz display.
- Whether the Linux shader changes compile, or the change works beside the one that hands frames to the Linux app.
- How an image looks when its first row is the half-shown one.
- How scroll mode and the cursor trail look while the text moves. Both were changed to follow it, and nobody has checked them on screen.

## Faults to fix in ticket 2

- **A click on the half-shown bottom row hits the row above.** **Verified** live. `posToViewport` limits the row to the last whole one.
- **Dragging a selection past the edge moves by whole rows,** and drops the fraction when it starts. Read in code.
- **The Quick Look and input method popups can sit up to a row off,** because neither adds the shift. Read in code.
- **The cursor trail guesses.** It treats a cursor move within 0.1 s of a scroll as part of the scroll. The renderer should say which it was.

## Tickets

### 1. Keep the movement Ghostty drops

Take `ghostty-scroll-remainder.patch` from the prototype, `394c8b2f4`, and make it a commit in `zen-ghostty`. It changes how far every whole-row scroll moves, on the Mac and on Linux. Offer the fix to Ghostty, if Drew agrees.

Done when:

- A 600 pt swipe at 10 pt per event sends a mouse-reporting program 26 rows at the default scroll speed and a 34 px row.
- The Mac app, the Linux app and the server build with the change.
- The release notes say that trackpad scrolling in fullscreen programs moves further.

### 2. Scroll the scrollback by the pixel

Everything under Decisions, the proposed lines Drew accepts, and the four faults above.

Done when:

- Shell scrollback follows the fingers, overshoots at both ends and settles.
- A click, a link and a selection land on the row under the pointer at any position, the half-shown rows included.
- Fullscreen programs scroll as ticket 1 left them.
- Scroll mode's cursor and the cursor trail stay on their text, checked on screen.
- A drag holds the display's frame rate on a 120 Hz display, with and without heavy output.
- One integration test scrolls a live surface to a position between rows and reads it back.
- `apps/macos/docs/terminals.md` no longer says scrolling is whole-cell, and `docs/config/config` describes what `scroll-multiplier` now means. Its "1 = raw" is wrong once 1.5 is the value that follows the fingers.

### 3. Find out whether fullscreen programs can scroll by the pixel

A prototype, not a feature. The program redraws its own rows, so ZenTerm never learns that they scrolled. There are two routes:

- **Inference.** After a wheel event, ZenTerm compares the old and new rows, finds the block that moved and slides it into place. A prompt box that did not move stays still. It needs nothing from the program, and it may guess wrong.
- **A protocol.** kitty 1.0 has one, `OSC 2254`. It is exact, but each program has to adopt it. Claude Code's changelog did not mention it on 2027-01-01.

Try inference first, because it can work in Claude Code without a change to Claude Code.

Done when:

- A recording of Claude Code in fullscreen mode shows its transcript sliding while the prompt box stays still, or a written result says why it can't.
- The result counts the wrong guesses over a real session.
- Drew decides whether it becomes a feature.

## Open questions

- **Does ticket 2 ship before ticket 3 has an answer?** A shell pane would glide beside a Claude Code pane that steps. Suggested: ship it, because ticket 3 may have no good answer.
- **Where do the curves live once Linux scrolls by the pixel?** GTK reports the speed at release and leaves the coast to the app, so Linux needs code of its own. Suggested: keep `ScrollPhysics` in the Mac app, because its numbers are AppKit's, and decide when the Linux work starts.

## Risks

- **The drawing change is the cost.** It is a 444-line change across Ghostty's renderer and shaders, and it builds on the cursor change. A Ghostty upgrade may break it. If Ghostty ships its own pixel scrolling, drop ours.
- **AppKit's feel may change.** The constants are a copy from macOS 27 and will not follow.
