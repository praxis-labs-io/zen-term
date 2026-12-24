# ZenTerm updates

The sidebar announces a release. **What's New** opens one dialog where the person can read the highlights, update and relaunch. An update never interrupts work with a dialog of its own. The person can close the dialog, keep working and come back to the same update.

## Sidebar

One card above the footer, at the existing sidebar width. Center the origami mark and **ZenTerm 2.1.0 Available** on one line, with the offered version in place of `2.1.0`. Below it, a full-width dimensional **What's New** button. Use `Spacing.s12` insets and `s10` between the two rows. No subtext, disclosure, count, progress, Later or install action. Keep this headline and button through download, preparation, failure and ready. Don't rebuild the card on progress ticks.

The entire card opens the dialog, with one accessible action and one focus stop. The collapsed sidebar's update button opens the same dialog. Use the accent for the mark and live dot, warning for a security update. Announce a security update in the accessible label, not a second line. When the version is unknown, use **Update Available** and **View Update**. Never substitute the installed version.

While a window shows the dialog, remove its card **and its reserved space** and suppress its collapsed update button. Restore the entry point that fits the current sidebar when the dialog closes if an update remains. Other windows keep their own entry points. The comparison view in the design preview shows both surfaces for review, not at runtime.

## Dialog

Use `ModalShell` at `ChromeMetrics.Modal.standard`, with window dimming. Retain the existing modal's close, Escape, backdrop and focus behavior. Use a fixed header and footer around a vertically scrolling `FadingScrollView` for the notes. Fit short content; constrain long content to the window without changing its minimum size. Hold the reading position and dialog geometry across progress ticks and footer changes.

- **Header:** left aligned, accent origami beside the subdued version line `ZenTerm 2.1.0`, then **What's New** in `ChromeType.Showcase.heading`. Close at top right. A security release uses **Security Update** as the heading, with the security fix first in the notes. Keep the dialog mark in accent.
- **Body:** a short list of highlights. Each has a neutral leading glyph, semibold title and one supporting sentence in subtle ink. Follow with **View Release Notes** and the external-link arrow. No extra section title. Keep the link accessible even with six long notes.
- **Footer:** `ModalActionBar` alignment. One `ShowcaseAction` at `.footer` for the primary action. Other actions are text-only `AppButton`s, no rest fill. Skip sits at the leading edge; Later sits beside the primary action at the trailing edge. No horizontal dividers. Use modal insets and spacing to separate sections.
- **Surface:** `CardChrome` at `.float` for the sidebar and `.modal` for the dialog. Borrow the onboarding sample frame's soft upper-left accent glow, gradient between raised fills and fine lit edge. Fade the header into the body. Use `Theme.current`, `ChromeMetrics`, `ChromeType` and the existing `ShowcaseAction` skin, not fixed green or a screenshot. No onboarding stage, waves, stars, folds, watermark or extra logo. Document this use of Showcase type, actions and accent in `docs/design-system.md` when implemented.

### Actions and states

| State | Footer | Behavior |
| --- | --- | --- |
| Offered | Skip This Version · Later · Update | Update starts the download and keeps the dialog open. Omit Skip for security releases. |
| Downloading | Downloading, percent, full-width progress bar | Percent only for known lengths. No Hide, disabled action or second progress display. |
| Preparing | Preparing, full-width progress bar | Extraction is a new phase. Use an indeterminate bar while the fraction is unknown. Never restart the download percentage. |
| Ready | Later · Relaunch | Both right aligned. No status sentence. An offer Sparkle has downloaded starts here. |
| Download failed | Couldn't Download Update · Later · Try Again | Keep the notes and replace the progress footer. Try Again starts a fresh attempt. |
| Retrying | Checking, full-width indeterminate bar | Shows from Try Again until the fresh check answers. |

**Later, Close, Escape and backdrop click** close this window's dialog without replying to Sparkle, discarding the offer or stopping work. The card returns. Only **Skip This Version** sends `.skip` and clears the offer across windows. **Relaunch** closes the dialog and requests installation. If quit is refused, keep the ready offer available and let Relaunch invoke Sparkle's termination retry. Do not show a second confirmation or a special refused-quit layout.

The close control remains available through progress. Keep focus inside the dialog; when a focused action disappears, move focus to a stable element such as Close. Never auto-focus or trigger Relaunch on completion. Restore focus to the opener if present, otherwise to the prior work surface. Expose the phase and determinate value to accessibility without announcing every byte. Honor Reduce Motion.

### Missing data and other outcomes

- **No bullets:** keep the same sidebar card. What's New opens the same branded shell, with **ZenTerm 2.1.0 Available** and the release link grouped in the header, no empty list or separate link section. Keep the same actions and security restrictions. No separate compact design.
- **No release metadata:** use a single **ZenTerm Update** heading, no version, highlights or guessed link. Show the live progress or ready actions. Adopt real metadata if it arrives.
- **Up to date / couldn't check:** a user-requested check gets the existing toast. Background checks stay quiet. Neither creates a card. A failure after the person chose Update is not a background check failure.
- **Installed, skipped, superseded or cleared:** remove stale UI and replies across windows. A replacement release starts with its own notes, state and scroll position. Debug > Update Simulator > Clear resets the simulation.

## State ownership and Sparkle

`ZenUpdateDriver` translates Sparkle events. `AppUpdate` owns the app-wide release, phase, optional fraction and live reply or termination retry. `UpdateFlow` exposes presentation state and guarded actions. Each `UpdatePresenter` owns only its window's presentation. The card and dialog read the same state; the card is not the source of truth. Keep Sparkle out of views.

1. Treat the initial offer and ready-to-install callbacks as distinct single-use replies. Consume the current reply before invoking it. Change the shared phase before another click or another window can answer. Reject actions for stale offers, skipped versions and busy phases. A quit retry is repeatable, not an installation reply.
2. Track download and extraction separately. Reset byte counts on a new download, clamp known fractions and discard the download fraction on extraction. Closing a window must not affect the shared operation.
3. Remember a person-initiated attempt independently of Sparkle's check flag. On a download error, acknowledge Sparkle once, retire the old reply and retain a recoverable failure through session dismissal. If no dialog is visible, announce the failure once with a toast and keep the card. Do not reopen a dialog unasked.
4. Try Again goes through `UpdateController` after the old session ends. Coalesce repeated requests, show pending feedback and obtain a fresh check and reply. Resume download only for the same release; present a different offer for review. If the check fails, leave retry available. If the release is gone, clear the stale offer and report the check result. Never reuse a consumed reply or let old cleanup erase a new session.

## Release highlights and links

Keep `docs/release-notes/vX.Y.Z.md` as the authoring source and the existing `<!-- card ... -->` block as the short appcast description. Author three or four highlights when warranted, fewer for small fixes. Keep one line per highlight. Example:

```md
<!-- card
- [server] Work on Linux over SSH: Open a Linux machine's workspaces, panes and agents in this window.
- [globe] Open pages beside your terminal: Keep a site, a local dev server or a file in a pane, drawer or float.
- Make the palette yours: Favorite commands and change their shortcuts in the command palette.
-->
```

- Read up to six nonempty `- ` or `* ` bullets in order. A structured line has an optional `[icon] ` prefix then `Title: sentence`. Split at the first `: ` with nonempty sides. Keep later colons in the sentence. Render plain text, not HTML or Markdown. Use an allowlist of bundled neutral marks (`server`, `globe`, `terminal`, `key-round`); default to `terminal` for a missing or unknown icon. Never load a path or URL from a note.
- Preserve unstructured bullets as text-only rows. Old descriptions can contain colons in ordinary prose. Mark new structured descriptions explicitly in the feed so old bullets are not reinterpreted. Keep the standard description readable by installed clients: publish plain `Title: sentence` bullets without icon codes and carry the format marker and ordered icon hints in Sparkle item metadata. Use one direct child of `<item>`: `<zenTermHighlights>v1:server,globe,terminal</zenTermHighlights>` for the example above. Read the string at `SUAppcastItem.propertiesDictionary["zenTermHighlights"]`. After `v1:` there is one comma-separated mark name per published bullet, in order, using `terminal` for omitted icons. Absent metadata, an unknown format version or a count mismatch means plain bullets for the whole list. Verify the pinned Sparkle reader before enabling the producer.
- Publish `sparkle:releaseNotesLink` as `https://zenterm.io/releases#vX.Y.Z`, matching the site's release tag ID. Use the offered version to resolve older GitHub links to the same site. Open in the browser. Never point to the installed build or an unrelated latest release. Keep the signed enclosure, version pin and download host unchanged. Verify the anchor in the website release sync. Don't name a provider-specific button in new notes.
- The producer rejects a card block with an unknown icon, an unstructured line or more than six highlights, so a typo fails the release instead of reaching the reader's fallbacks. Notes with no card block publish plain bullets with no metadata.
- The site syncs from the published release, so the anchor is missing between publication and the site deploy. Sync right after the release.
- Keep the release guard against empty highlights. Update `bin/release`, the release skill and `docs/releasing.md` together. Historical release files need no rewrite.

## Work items

Each item is one reviewable PR. Land the reader before the publisher. Keep tickets in Linear, with these acceptance criteria and a link here.

### 1. Shared update lifecycle and retry

Separate preparation from download, preserve failures, handle missing metadata and make Later a presentation-only action. Add the fresh-check retry path and deterministic simulator scenarios for preparing, failure and retry.

**Done when:** tests prove single-use replies across two presenters, close and reopen during work, unknown lengths, extraction reset, failure followed by session dismissal, duplicate retry, changed or missing offers, and refused quit followed by another Relaunch. Existing quiet checks and simulator clear still work.

### 2. Release highlight reader and website destination

Introduce structured and legacy note rows, the versioned feed contract and the version-specific website link. Supply representative simulator data without depending on the live site.

**Done when:** fixtures exercise the pinned Sparkle reader, including old feeds, missing or unknown metadata, optional icons, colons, six-note limits, empty notes and version anchors. The example above round-trips with the expected titles, sentences and marks.

### 3. Sidebar and dialog

Build the agreed surfaces using items 1 and 2. Replace the card's direct answers with the single entry point. Keep the dialog mounted during work, suppress the entry point per window and restore it on dismissal. Cover standard, critical, long, legacy and missing-data scenarios in the simulator. Update the design-system guidance.

**Done when:** presenter tests prove the right window hides and restores its entry point, dismissing never consumes a reply, all windows follow state changes, and the site link receives the offered version. The native UI has been reviewed for every state, short windows, keyboard and VoiceOver, Reduce Motion, light and dark themes and neutral accents. The review checklist stays in chat.

### 4. Publish structured highlights

Teach the release tooling to validate the authoring block, emit the agreed metadata and compatible description, and publish the versioned website link. Update the release instructions and website sync checks.

**Done when:** a local fixture generates an appcast accepted by the new reader and readable by the old bullet parser, with no icon syntax leaked into legacy text. Empty releases still fail validation. The version anchor resolves, and the enclosure and signing inputs are unchanged. No public release is required for this proof.

When the work ships, fold lasting ownership constraints into `docs/architecture.md` and remove this spec.
