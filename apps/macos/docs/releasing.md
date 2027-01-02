# Releasing

How a public ZenTerm release is cut, and the parts of `bin/release` that are
load-bearing. The `release` skill drives the flow; this file is the reference
behind it.

Public releases are cut locally with `bin/release`: preflight (clean main, tags,
cert, notary profile, Sparkle key, Finder access) → `bin/check` → curated notes →
assemble and Developer ID sign (`bin/package-app`) → notarize and staple app and DMG →
verify → appcast → tag `vX.Y.Z` → publish to this repo's Releases. arm64-only. The version's
source of truth is the git tag.

## The `zen` CLI ships inside the app

`bin/package-app` copies `zen` out of the same `swift build -c release` into
`Contents/MacOS/zen` and signs it, as `com.drucial.ZenTerm.zen` (or `.dev.zen`), after
Sparkle and before the outer app. On the Developer ID path that signature carries the
hardened runtime and a timestamp like every other Mach-O, so the app's notarization covers
it and `codesign --verify --strict --deep` checks it.

**The path is a contract.** libghostty appends the app binary's folder to every pane's
`PATH`, so `zen` must sit beside `ZenTerm` to run in a pane with no install. Outside
ZenTerm, install is a symlink to `/Applications/ZenTerm.app/Contents/MacOS/zen`, and
`zen --version` reads the version from the `Info.plist` two folders above wherever that
symlink resolves. Moving or renaming the binary breaks every installed link.

`zen setup claude`, `zen setup pi`, and `zen setup agy` read their files from
`Contents/Resources/ZenTerm_AgentSetup.bundle`, found the same way. Each setup records
the app's `CFBundleVersion` and uses its `shipped-digests.txt` to recognize earlier copies.
The app updates untouched older setups when their agents start. It asks before updating
Claude and Pi setups with edits. `Pi/shipped-digests.txt` also keeps the digests of the skills
earlier builds installed, so setup can remove an untouched one: never drop them. Antigravity setup refuses to overwrite edited files
and leaves them in place on removal. An older app build leaves a newer build's untouched copies alone.
`zen setup <agent>` without `--keep-edits` replaces an untouched copy from any build.
Antigravity records the build and each installed file's digest in its build stamp. Its shipped digest list
identifies earlier copies by path.
`--keep-edits` installs missing or outdated integrations and reports why it skips
edited, newer, or current integrations.

**A static Linux `zen` ships for each Linux CPU.** `bin/package-app` runs `bin/linux-zen build`
for a dev and a release package. That builds `zenterm-core` for each arch's musl target with the
Rust in `mise.toml`, links it into `zen` with the swift.org toolchain and its static Linux SDK, and puts `zen.gz` and `ZenTerm_AgentSetup.bundle` in `Server/linux/<arch>/` beside
that arch's server. `bin/package-app` copies those folders into `Contents/Resources/linux`,
then removes both from `Server/linux`, where a `bin/run` build would install them.
After packaging, `bin/release` runs `bin/linux-zen check`, which expands each `zen.gz` on the
Mac and runs `zen list` and `zen pane run --wait` against the matching server in a Linux
container. It runs
`zen setup claude --keep-edits` and `zen setup pi --keep-edits` twice to check
that they install the integrations on the first run and skip them on the second.
It runs `zen page new spec` to check that the page templates and the Markdown renderer
ship beside the Linux `zen`, and that a second run refuses the folder. It then keeps a page by
name and finds it with `zen page list`.
The Linux agent setup bundle carries the same build number as the Mac app, so
setup can recognize integrations installed by a newer build.
`bin/package-app` writes the app's version into that bundle's `Info.plist`, where
`zen --version` on Linux reads it. `bin/release` fails unless the app's `zen --version` and
the Linux one both print the release version.

## ZenTerm Server ships inside the app

`bin/package-app` copies `Server/ZenTerm Server.app` to
`Contents/Library/LoginItems/ZenTerm Server.app`, where `SMAppService` finds a login item.
It signs the server's executable and then its bundle as `com.drucial.ZenTerm.Server`, with
zen-server's `distribution/macos-entitlements.plist`, which `bin/build-zenterm-server` copies
to `Server/entitlements.plist`, after `zen` and before the outer app.
On the Developer ID path both carry the hardened runtime and a timestamp, so the app's
notarization covers the server. It copies `Server/linux` to `Contents/Resources/linux`, the
Linux payloads zen-server's install copies to a Linux machine. They are not Mach-O, so the outer
signature seals them as resources.
zen-server's `scripts/zenterm-server` compiles in
ZenTerm's Developer ID team, which the server checks an installed bundle against, and an
empty releases URL, so the bundled server refuses `update`.

**An update leaves the old server running, and the next launch replaces it.** The core runs the
LoginItems executable directly, so after Sparkle swaps the bundle the old core runs on from the
removed file. The new app's first connect restarts it onto the bundled server, and each holder
keeps its programs through that ([server](server.md)). A program started before the update
stays under the old holder, so its permission prompts still come from the old binary's path.

**Gate for a release that changes the protocol generation.** `ServerConnection.generation` and
the pinned zen-server's `GENERATION` move together. The old core refuses the new app's hello, and
the restart is the only way past that, so check it before `bin/release`, on packaged builds kept
apart from the installed app:

1. Launch the last release's build and leave a program running in a pane.
2. Quit it, replace it with the new build and launch.
3. The pane shows the same program, still running, and the log holds
   `restarted onto the bundled server`. Its reason is the version or the executable, since that
   check runs before the hello. The generation refusal is the reason only when both match.
4. No pane fell back to running directly: the log holds no `running the pane directly`.

## The app declares microphone access

`bin/package-app` signs the outer app with the `com.apple.security.device.audio-input`
entitlement and writes `NSMicrophoneUsageDescription` into its `Info.plist`. macOS treats a
microphone request from a program in a pane as ZenTerm's, and under the hardened runtime it
refuses that request with no prompt unless both are present.

## zen-term-releases stays archived

Builds before v1.0.0 poll a frozen `SUFeedURL` in `zen-term/zen-term-releases`, which
now serves a hand-off appcast pointing here. **Never delete that repo** (the old feed
404s and those installs stop updating silently) and **never publish a release there**
(it moves `latest` for every old install).

## The website reads the repo

`zen-term-web`'s `scripts/sync-docs.mjs` pulls the config references and the
shipped third-party notices from `praxis-labs-io/zen-term`, and the release notes from
this repo's Releases API. Run
`pnpm sync-docs` on a branch there after a release. For a major or minor release, also update
the release banner, which the sync does not touch: follow "After a ZenTerm release" in that
repo's `AGENTS.md`. Then commit and merge.

**It reads published state, so ordering is the whole trap.** Run it before
`bin/release` has published and it syncs the previous version, succeeds, and commits
nothing new. There is no error. Confirm the new `content/release-notes/vX.Y.Z.md`
exists before opening the PR, and confirm `id="vX.Y.Z"` is on `zenterm.io/releases` after
the merge, because merging is not deploying.

**The appcast links to that anchor before it exists.** The sync reads the published
release, and publishing it also moves `latest/download/appcast.xml`, so installed apps
offer the version first. Until the site deploys, View Release Notes opens the releases page
at the top with no entry for the version. The update and its highlights don't depend on the
site. Sync right after the release.

Three details in that script are load-bearing and cost a wrong document if changed:

- **Every fetch is pinned to the release tag**, not `main`. The notices have to match
  the binary that shipped, and a reference read off `main` documents config nobody is
  running yet.
- **The notices come from `apps/macos/Sources/ZenTerm/Resources/THIRD-PARTY-NOTICES.md`,** or from
  `Sources/ZenTerm/Resources/THIRD-PARTY-NOTICES.md` at v2.3.0 and older tags. The
  lowercase `apps/macos/docs/third-party-notices.md` beside it is a maintainer re-probe procedure
  about something else. raw.githubusercontent is case-sensitive, so pointing at the
  lowercase path publishes the wrong document as the app's license disclosure. APFS is
  case-insensitive, so check this with `git ls-files` rather than `ls`.
- **The example theme is `docs/config/themes/zen-ink`.**

## Versioning

Bare `bin/release` patch-bumps the last tag. `bin/release major|minor|patch` picks
a component; `bin/release X.Y.Z` names one outright. A version is refused if it
does not ascend past the last tag, including one named by hand.

**Three guards there are load-bearing. Do not simplify them away.**

- **A tag already at HEAD means resume, not bump.** This is what stops a rerun from
  stranding a half-published tag.
- **`git describe` is `--match`ed to `vX.Y.Z`, and the resolved version is
  re-checked against the semver regex.** An unfiltered describe hands a `checkpoint`
  tag to the bump arithmetic and publishes the garbage.
- **The version resolves after `git fetch --tags`.** A stale local tag set otherwise
  publishes below what is already released.

**Rerun a failed run the way you invoked it**, `bin/release minor` again rather than
bare. Until the tag exists nothing records which bump an interrupted run intended, so
a run that died in notarization and is restarted bare resolves to a patch: `0.10.1`
where `0.11.0` was meant, published and permanent. Once the tag is there, a bare or
bump invocation resumes it; naming a different version starts a new release.

Two rules are not negotiable, because a published tag is permanent: never reuse a
version, even after a release that failed halfway, and never go backwards.

**What each component means.** ZenTerm is an app, so the number says how big the release is to the
person using it. It is not a compatibility promise, and semver's breaking-change rule does not apply.

| Bump | Means | Shipped as |
|---|---|---|
| **patch** | Fixes and polish to what is already there. | `v0.4.1`, `v1.5.2` |
| **minor** | Something new to use, or a default, shortcut or config key that changed. The usual release. | `v1.5.0`, `v2.2.0` |
| **major** | What ZenTerm is changed. | `v1.0.0` open source, `v2.0.0` work across machines |

- **Start from minor.** Drop to patch when the notes would have only fixes and polish.
- **A major is Drew's call.** Size, commit count and changed defaults never add up to one. Propose a
  minor, and say so if the headline changes how you would describe ZenTerm to someone new.
- **A change to someone's habits or config costs a notice, not a major.** When a default shortcut
  moves or a config key goes away, the notes list the old and new, and the app says so once. Where
  the old behavior still works, the app offers to keep it, as `MovedShortcuts` does.
- **Dropping a macOS version can ship in a minor.** The notes say so at the top.

## Notes

Notes live in `docs/release-notes/vX.Y.Z.md`, one file per version, curated from the
git log into copy for the person downloading (the rules in `core/docs/copy.md`). Write the file, then cut the release pointed at it:

```
bin/release --notes-file docs/release-notes/vX.Y.Z.md
```

Bare `bin/release` opens `$EDITOR` on a raw scaffold instead, which is a starting
point, not the notes.

**The `<!-- card ... -->` block holds the highlights the app shows**, one to six lines of
`- [icon] Title: sentence`. The icon is optional, one of `server`, `globe`, `terminal` or
`key-round`. `bin/release-appcast check <notes>` prints what will publish or says what can't.
`bin/release` runs it before notarizing and stops on a block that is empty, unclosed or
malformed. Notes with no block, such as the scaffold, publish their bullets as plain text.

## Variants

`bin/package-app` alone produces the daily-driver build and stamps
`<last-tag>+<commits since>` (e.g. `0.1.0+7`), so a dogfood bug report names an
exact build. It counts **commits, not PRs**: main carries direct-to-main commits
alongside squash-merges. `CFBundleVersion` stays the total commit count, because it
must be globally monotonic for Sparkle and `+N` resets at every tag.

`bin/package-app` defaults to the `dev` variant: it builds "ZenTerm Dev"
(`com.drucial.ZenTerm.dev`, its own icon, no Sparkle feed) to `~/Applications`, so
the daily driver runs beside the installed release without either one hiding the
other in Raycast or the Dock. `bin/release` passes `--variant release` for the
shipping identity ("ZenTerm", `com.drucial.ZenTerm`, release icon, public appcast).
Both variants read the same `~/.config/zen-term` config.

Without `--identity`, `bin/package-app` signs with the keychain's "Apple Development"
identity, and ad hoc only when there is none. TCC keys Accessibility and Screen
Recording grants to the designated requirement: ad hoc's is the cdhash, which every
rebuild changes, and a certificate's is the bundle id and team, which survive it.
Hardened runtime and the timestamp go on only for a Developer ID identity.

## One-time setup

A "Developer ID Application" cert in the keychain, and:

```
xcrun notarytool store-credentials zenterm-notary --apple-id <id> --team-id <team>
```

with an app-specific password, plus `gh auth login` with push access to this repo.

The Linux `zen` needs the swift.org toolchain and static Linux SDK pinned in
`bin/lib/linux-swift.sh`, and `mise` for the Rust that builds `zenterm-core`. The Linux zen CI job and `bin/release` use those same pins.
Install the toolchain through swiftly. The release check also needs a running Docker.
`bin/linux-zen preflight` prints the install commands for any missing Swift inputs.

Keychain reachability from the tool shell is not a fixed property: password items
are ACL-gated to the requesting context and the grant persists once made, so try the
read before calling a credential unreachable. Finder Automation (AppleScript)
is a **separate** TCC permission, so `bin/make-dmg`, which drives Finder, can fail
even when keychain reads succeed.

## Third-party notices

Re-probe the shipped binaries when the `vendor/ghostty` pin, Swift toolchain, or
static Linux SDK moves. Update `apps/macos/Sources/ZenTerm/Resources/THIRD-PARTY-NOTICES.md`
using `apps/macos/docs/third-party-notices.md`.

## Auto-updates

Sparkle fetches `appcast.xml` from `releases/latest/download/`, verifies its EdDSA
signature and installs. `bin/release` uploads a single-item appcast beside each DMG, and
its enclosure points at `releases/download/vX.Y.Z/`, never `latest`, because the
signature covers one exact file. `ZenUpdateDriver` routes Sparkle's UI into the update
card above the sidebar footer and the update dialog, which shows the appcast's bullets and links to
that version's entry on `zenterm.io/releases`, whatever link the appcast carries. A `swift run`
build has no `SUFeedURL`, so updates are inert in dev.

`bin/release-appcast write` generates the appcast. The description carries plain
`Title: sentence` bullets, because installed builds print them as they are. The icons go in
one `<zenTermHighlights>v1:server,globe</zenTermHighlights>` child of the item, one per bullet
in order, and `ReleaseFeed` shows titles and icons only when the counts match. Plain notes
carry no such element. `bin/tests/release-appcast.mjs` checks the script against
`bin/tests/fixtures/appcast.xml`, and `ReleaseAppcastTests` reads that file through Sparkle.

In a debug build, Debug > Update Simulator feeds the same driver each update state instead, with
fake replies that log what Sparkle would have done.

**The signing key exists. A new release machine imports it, never generates one.**
Every shipped build freezes the public half as `SUPublicEDKey`, so a second key signs
updates every install rejects. Move it over a trusted channel and shred the file:

```
.build/artifacts/sparkle/Sparkle/bin/generate_keys -x zenterm-eddsa.key   # old machine
.build/artifacts/sparkle/Sparkle/bin/generate_keys -f zenterm-eddsa.key   # new machine
.build/artifacts/sparkle/Sparkle/bin/generate_keys -p                     # must print SUPublicEDKey from bin/package-app
```
