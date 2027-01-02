# Placing terminals on a machine with no app

**Open.** Both bugs below are unfixed. Nobody is working on them.

A machine you add from the Mac runs ZenTerm Server and `zen`, and no app. This spec holds the two bugs that exist because of that.

## A terminal whose tab is gone stays hidden

Only the Mac a terminal runs on may decide that the tab a float or split waits for is gone (`OrphanPlacer.reopening`). That keeps two Macs from reopening one tab twice. A machine with no app decides nothing, so such a terminal stays unshown. It keeps running, and `zen` can still read, send to, wait on and stop it.

A first fix let every app decide from the machine's document and reopen the tab under one hashed key, with the merge keeping one tab and handing the terminals back when a late save lands. Review found it lost panes on the handback, in two ways. Both look settled in today's code, which is **inferred** from reading it:

- **A late save of the original tab dropped a pane another app added to the reopened tab.** `added` in `core/crates/zenterm-core/src/layout/tab_merge.rs` now tells a moved pane from a closed tab, and the layout tests cover the handback.
- **A handback closed a child page.** `WindowControlCoordinator.closeChildren` now closes by pane token only a page whose parent has no server terminal, since a released token can be a detach.

Show both with two apps racing, then rebuild the fix on them.

## Tickets

1. **ZEN-1201: Show a waiting float or split whose tab is gone on a machine no app runs on.**
   - A float or split on a machine with no ZenTerm of its own, whose labeled tab is gone, opens as a tab on the attached Macs exactly once. The document holds it once.
   - With two apps showing that machine's document, the document never holds two tabs for it.
   - A tab another app saves more than `LayoutRecorder.longestWait` after its terminal started gets no duplicate in the document.
   - Tested below the window, including two Macs racing.
2. **ZEN-1302: Reopen a helper whose parent's tab is in another machine's document once, when that tab saves late.** Blocked by ZEN-1201.
   - A helper on machine A whose parent's tab is in machine B's document, reopened because that tab looked gone, is held once after the tab saves late, in either write order.
   - Tested below the window, including two apps racing.
