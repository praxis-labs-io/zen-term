# Optimized animation

**A build to evaluate, not a plan to ship.** It lives on the `optimized-animation` branch. A switch in the
running app flips between the current motion and this one, so the two can be compared in place.

## What motion is for here

- **Direction.** Tabs move sideways and workspaces move up and down. The canvas movement is how a person knows
  which way they went, so it keeps its full travel.
- **Changes the person did not make.** Agents open panes, dock floats and move work in the background. Motion shows
  what changed and where it went.
- **Character.** The polish goes into cards that travel, because those are the moments people notice.

A keypress inside a list needs none of these, so it gets an instant answer.

## The rules

| Rule | Value | Applies to |
|---|---|---|
| One curve | `landingTiming` (0.16, 1, 0.3, 1) | everything that travels |
| Fade | 120 ms, `easeOutTiming` | hover fills, veils, tooltips, crossfades |
| Leave | 180 ms | drawers closing, toasts leaving, floats minimizing |
| Travel | 200 ms | tabs, workspaces, drawers opening, splits, the sidebar, folds, the tab pill |
| Card | 250 ms in total, with the 1.012 landing inside it | docking, pane moves, Focus Mode |
| Touchdown | 200 ms of travel, 320 ms in total: it arrives 2.5% large, then settles | a float opening |
| Rise | rows move up 8 pt and across 6 pt over 200 ms, 10 ms apart and 60 ms at most | a palette opening |
| Origin | where the thing lives | floats from their button, popovers from their trigger |
| Instant | no motion | a list's focus or cursor fill moved by a key or the pointer |

Reduce Motion behaves as it does today.

## The switch

`Motion.Style` is `.current` or `.optimized`, and every duration above reads from it. A Debug menu item flips it.
The switch never ships: a decision to keep a rule replaces the old value and deletes the switch.

## Commits, in order

Fixes come first and are on in both styles.

1. **Resume an interrupted drawer slide.** `Motion.drawerSlide` starts from the panel's presentation transform, and
   the canvas constraint starts from its shown value.
2. **Resume an interrupted canvas slide.** `Motion.slideSwap` starts both canvases from where they are drawn.
3. **Honor Reduce Motion on the page fold chevron.** `.zd-caption::before` in `zen-kit.css`.
4. **Add the switch and the shared scale.** No visible change in `.current`.
5. **Move cards one way.** `FloatFlight` and `PaneSlide` share one path on `landingTiming`, with no smoothstep and
   no `easeIn`.
6. **Fly the pane into Focus Mode.** It travels from its real frame with the card move, and nothing fades.
7. **Answer palette keys at once.** No highlight glide on an arrow key.
8. **Grow popovers from their trigger.**
9. **Show the next tooltip at once** while one is showing or has just closed.
10. **Draw the command palette before its hidden rows are built.** On in both styles.
11. **Lift palette rows in** as one opens. **Slide one palette to another** inside a card that holds still, in the order
    command palette, workspaces, agents. Nothing fades, so the card is never empty.
12. **Set a float down** once it has arrived.
13. **Move the pill with the canvas.** Its leading edge takes the canvas curve and its trailing edge follows a beat behind.
14. **Slide the sidebar's list when it shows another machine.** Sideways, in tile order, as tabs move.

## Out of scope

Press feedback stays as it is: `docs/design-system.md` says a pressed control looks like hover.

Drawers, splits and the sidebar animate layout constraints on the main thread. Whether that drops frames is unknown.
Profile it before changing it.

## What to compare

- Press the next tab shortcut three times fast. Each canvas continues from where it is drawn.
- Press the bottom drawer shortcut twice fast. The drawer turns around without a jump.
- Dock a float, then enter and leave Focus Mode. The two read as the same move.
- Have an agent open a split, then a helper float. You can tell what changed without looking for it.
- Open the command palette and hold the down arrow. The highlight keeps up.
- Turn on Reduce Motion and repeat. Nothing travels.
