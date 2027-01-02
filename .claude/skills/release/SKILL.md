---
name: release
description: >-
  Cut a public ZenTerm release end to end. Resolves the version, curates
  docs/release-notes/vX.Y.Z.md from the git log into copy for the person downloading,
  checks the docs that publish alongside it, runs the gate, hands over the bin/release
  command, then verifies what published and syncs the marketing site. Manual invocation
  only, never auto-run: use it when Drew asks to cut a release, not because main looks
  ready.
---

# Release (zen-term)

`bin/release` already handles the mechanical half: signing, notarizing, stapling,
tagging, the appcast, the docs sync, the upload. It is careful and rerun-safe, and
this skill does not reimplement any of it.

What it does not do is judgement. Which commits a stranger cares about, what the
version should be, whether a doc about to become public is still true, and how
the notes read. That is this skill.

**Drew runs `bin/release` himself.** It publishes a permanent public tag and a
downloadable build, so phases 1 to 5 stop at handing over the command. Phases 6
and 7 resume once he reports it finished: a release is not done until the
artifacts are verified and the website carries the new version.

## 1. Scope the release

- `git fetch --tags`, then confirm `main` is checked out, clean, and even with
  origin. Anything else stops here.
- `git log <last-tag>..HEAD --no-merges` for the range.
- Sort every commit into **user-facing** or **internal**, and show the split.
  Internal work is most of a typical range: build scripts, CI, agent config,
  refactors, test-only changes. It does not appear in the notes.
- A commit is user-facing if someone who only runs the app would notice, or if it
  changes what they download, install, or read.

Then propose the version (`apps/macos/docs/releasing.md` under "Versioning" governs which: minor unless the
range is only fixes and polish, and never a major because a default or shortcut changed) and
**get Drew's confirmation before going further**. The version becomes a permanent
public tag and cannot be walked back, so it is never chosen silently.

**Name what will be broken by this cut before anything publishes**, so it is a decision
rather than a discovery. A surprise in phase 7 arrives after the tag, the DMG and the
appcast are public and permanent.


## 2. Check the docs that ship with it

Run the `update-documentation` skill across the release range.

This matters more here than at merge time. `docs/config/*`
and the shipped `THIRD-PARTY-NOTICES.md` are public the moment the tag lands, and
the marketing site reads them from it, so a doc that is wrong at this moment becomes
the public documentation for a shipped version. v0.2.1 was itself a case
of this: a Settings row and the config reference both named a drawer-resize chord
that does nothing.

Fix what the range made wrong before writing the notes.

## 3. Curate the notes

Write `docs/release-notes/vX.Y.Z.md`. **Follow the Copy rules in `AGENTS.md`**:
curated, not a git log, written for the person
downloading rather than the person who wrote the patch.

Structure, as the existing files establish it:

- One line at the top saying what this release is.
- A `<!-- card ... -->` block of highlights: the short list the in-app update shows.
  See below.
- `## New` / `## Fixed` / `## Changed`, only the ones that apply. Bold lead-in
  naming the thing, then plain sentences about what changed.
- `## Install` and `## Reporting a bug`.

The card block feeds the in-app update and nothing else. `bin/release-appcast` publishes
its lines in the appcast, and the full prose goes to the GitHub release and, after phase
7, the website entry that View Release Notes opens. HTML comments don't render in either
place. Put the block right under the opening line:

    <!-- card
    - [server] Work on Linux over SSH: Open a Linux machine's workspaces, panes and agents in this window.
    - [globe] Open pages beside your terminal: Keep a site, a local dev server or a file in a pane, drawer or float.
    - Make the palette yours: Favorite commands and change their shortcuts in the command palette.
    -->

- Three or four highlights when the release warrants them, fewer for small fixes. Six is
  the limit.
- One line each: an optional icon, a title, a colon and a space, then one sentence with
  its period. The first colon and space ends the title.
- The icons are `[server]`, `[globe]`, `[terminal]` and `[key-round]`. A line without one
  gets `terminal`.
- Plain text. Markdown and HTML show as typed.
- Name the change, not the section. The Copy rules in AGENTS.md govern these lines too.
- In a security release, put the security fix first.
- Never name GitHub or a button in a highlight. The link opens the website.

Check `## Install` against current reality rather than copying the last file
forward. It has already gone stale once: the pre-v0.2.0 notes say "re-download to
update", which stopped being true when auto-update shipped.

**Every claim traces to the code, not to the commit subject.** A subject says what
was built. It does not say what a user sees, and the gap between those is where a
bullet goes wrong. v1.4.0 shipped one saying OSC 9;4 progress "shows activity on
its pane, its tab and its toolbar button", written off the subject "Read OSC 9;4
progress as the working level". `SurfaceAttention.tabState` maps `.working` to
`.idle`, and `progressChanged` only calls `renderDock()`, so the footer dot is the
one surface it reaches. The correction cost an edit to a public release body and a
second website sync. Find where each claim renders before you write it, and check
the bullet that sounds obvious as closely as the one you doubt.

Before showing Drew, run the mechanical checks. These are cheap and catch what
rereading your own copy does not:

    grep -c '—' docs/release-notes/vX.Y.Z.md    # must be 0
    grep -nEi 'seamless|powerful|beautiful|just works|simply|easily|quickly' docs/release-notes/vX.Y.Z.md
    bin/release-appcast check docs/release-notes/vX.Y.Z.md    # prints the highlights, or says what can't ship

Then show Drew the notes and get approval. Copy is the deliverable here.

## 4. Gate

`bin/check`, fully green. Build, test, `swift format lint --strict`, and
`swiftlint --strict` are all part of it, and CI enforces them.

## 5. Hand over

Commit the notes to `main`, then give Drew the command. **Name the version
explicitly** — the exact `X.Y.Z` confirmed in phase 1:

    bin/release X.Y.Z --notes-file docs/release-notes/vX.Y.Z.md

**Never hand over bare `bin/release`.** Bare, it patch-bumps the last tag, and
`--notes-file` does *not* set the version, so a notes file named `v0.4.0.md`
ships as a patch anyway. That is exactly how a minor feature release went out as
`v0.3.1` instead of `v0.4.0` (a published tag is permanent, so the number could
not be corrected). Naming `X.Y.Z` in the command makes it match the notes
filename by construction and removes the whole class of error. Before handing it
over, confirm the `X.Y.Z` in the command is the version phase 1 chose, not
whatever a bare patch-bump would land on.

Two things worth saying alongside it: a rerun after a partial failure is safe and
**resumes** rather than bumping (a tag already at HEAD is the signal), and the
run needs Finder Automation for the DMG styling, which preflight checks up front.

Stop here. Do not run it.

## 6. After the run

Resume once Drew reports the run finished, and verify what actually landed
instead of trusting the exit code:

- `gh release view vX.Y.Z --repo praxis-labs-io/zen-term --json assets` shows
  **both** the DMG and `appcast.xml`. A release missing the appcast leaves every
  installed copy unable to see the update.
- The appcast's `sparkle:version` matches the shipped build.
- Its `sparkle:releaseNotesLink` is `https://zenterm.io/releases#vX.Y.Z`, its
  `<zenTermHighlights>` names one icon per bullet, and no bullet starts with `[`.
- **The enclosure URL resolves and its `length` matches the DMG.** It is pinned to
  `releases/download/vX.Y.Z/` and carries an EdDSA signature for that one file
  (ZEN-253), so a wrong URL fails the signature check after a full download, with
  nothing on screen to say why.
- Mount the DMG and check the volume root: only the app, the Applications
  symlink, `.background`, and `.DS_Store`. See `bin/make-dmg`'s header for why
  this is worth a look every time (ZEN-203).

Shipped tickets are usually already **Done** from their merges. The exception is a
ticket that went in as a direct commit to main: the GitHub integration moves nothing
without a PR, so it is still sitting in Todo with its work shipped. ZEN-253 reached
v1.2.0 that way. Check the range's tickets rather than assuming, and move that one by
hand.

## 7. Sync the website

The release is not finished when the DMG is up. The marketing site carries the
docs and the release notes, and it does not update itself. **Start this as soon as phase 6
passes.** Installed apps already offer the version, and until the site deploys, View
Release Notes opens the releases page at the top with no entry for it.

In `~/Dev/zen-term-web`, on a branch off `main`:

    pnpm sync-docs

**For a major or minor release, update the banner** in `components/layout/release-banner.tsx`.
The sync does not touch it, so without this step it keeps announcing the previous version.
Follow "After a ZenTerm release" in that repo's `AGENTS.md`, which also covers the README
images, and get Drew's approval on the summary.

Then commit the new `content/release-notes/vX.Y.Z.md` (plus any changed doc it
pulled), open a PR, and merge. Render deploys from `main`.

**Order matters and the failure is silent.** `scripts/sync-docs.mjs` reads the
*published* state: raw.githubusercontent for the docs, and the GitHub Releases API for
the notes.

An unsynced site is a real failure. The script reads
`praxis-labs-io/zen-term` and pins every fetch to the release tag; `apps/macos/docs/releasing.md`,
under "The website reads the repo", holds the three details that cost a wrong document
if they move.

Ordering matters: run it before `bin/release` has published and it syncs the previous
version, succeeds, and commits nothing new. This step always follows phase 6, never
precedes it.

Verify the new `content/release-notes/vX.Y.Z.md` actually appeared before opening
the PR. An empty diff here means the release had not published yet.

**Then confirm the link installed apps open is live**, because merging is not deploying.
This reads the link out of the published appcast and looks for its anchor on the page:

    link=$(curl -fsSL https://github.com/praxis-labs-io/zen-term/releases/download/vX.Y.Z/appcast.xml \
        | sed -n 's|.*<sparkle:releaseNotesLink>\(.*\)</.*|\1|p')
    curl -fsSL "${link%%#*}" | grep -oF "id=\"${link##*#}\""

It prints `id="vX.Y.Z"`. No output means the entry is not live.

A green merge is not evidence the site updated. On v0.2.2 every check passed, the
merge landed, and the site still served the previous version a quarter of an hour
later (ZEN-205). Nothing in the flow noticed, because nothing looked. The release
is finished when that anchor is on the page, not when the PR closes.
