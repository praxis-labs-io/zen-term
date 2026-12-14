# Linux client

The plan for the Linux client project. ZenTerm's app runs only on a Mac; a Linux machine runs ZenTerm Server and `zen`, added from a Mac with Add Machine, as `docs/architecture.md` describes. This spec holds the work that exists because a machine runs no app. A Linux client would decide for its own machine, but a headless server still needs these fixes.

## A terminal on a machine no app runs on

Only the Mac a terminal runs on may decide that the tab a float or split waits for is gone (`OrphanPlacer.reopening`). That keeps two Macs from reopening one tab twice. A Linux machine runs no app, so nothing decides, and such a terminal stays unshown. It keeps running, and `zen` can still read, send to, wait on and kill it.

A first fix let every app decide from the machine's document and reopen the tab under one hashed key, with `LayoutMerge` keeping one tab and handing the terminals back when a late save lands. Review found it loses panes on the handback:

- A late save of the original tab can drop a pane another app added to the reopened tab, because `LayoutMerge.mergedList` cannot tell a handback from a tab close.
- A handback can close a child web pane: `TabController.applyLayout` closes the old float or drawer, which frees its pane token, and `WindowController.closeChildren` removes its child pages though the terminal is reattached.

Decide first: model a pane moving between tabs as distinct from a pane closing, in the merge and in the layout apply path. Then rebuild the fix on it.

## Tickets

1. **ZEN-1201: Show a waiting float or split whose tab is gone on a machine no app runs on.** zen-term, M.
   - A float or split on a machine with no ZenTerm of its own, whose labeled tab is gone, opens as a tab on the attached Macs exactly once. The document holds it once.
   - With two apps showing that machine's document, the document never holds two tabs for it.
   - A tab another app saves more than `LayoutRecorder.longestWait` after its terminal started gets no duplicate in the document.
   - Tested below the window, including two Macs racing.
2. **ZEN-1302: Reopen a helper whose parent's tab is in another machine's document once, when that tab saves late.** zen-term, M. Blocked by ZEN-1201.
   - A helper on machine A whose parent's tab is in machine B's document, reopened because that tab looked gone, is held once after the tab saves late, in either write order.
   - Tested below the window, including two apps racing.
