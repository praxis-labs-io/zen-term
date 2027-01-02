# Installation adoption through Sparkle checks

ZEN-1584 asks how many installations check for updates and how fast a release reaches them.
The first report after rollout will include people who have used ZenTerm for months.
Call that number **newly observed installations**. We have no install date.

## Decisions

- Count a random, opaque ID created on this Mac at first use and kept across upgrades.
  Never derive it from hardware, an account, a network address or other personal data.
  Treat it as pseudonymous. It links checks over time.
- Send the ID and running app version to ZenTerm with a Sparkle feed check. No launch
  beacon, extra timer, event queue, system profile or separate analytics request.
- Never collect commands, terminal contents, projects, paths, workspace data, agent
  activity or behavioral events. No fingerprinting or joins with other data.
- Disclose measurement before the first measured check. Offer an explicit opt-out
  independent of automatic updates. Preserve manual checks, scheduling, update UI,
  signing and installation whether measurement works or fails.

## What ships today

[Packaging](../../bin/package-app) sets the release feed to GitHub's
`releases/latest/download/appcast.xml`, pins `SUPublicEDKey` and sets a 3,600-second
interval. [UpdateController](../../apps/macos/Sources/ZenTerm/Features/Updates/UpdateController.swift)
starts `SPUUpdater` with `ZenUpdateDriver` and no delegate. The
`automatic-update-checks` setting controls background checks. Builds without
`SUFeedURL` stay inert.

[Release](../../bin/release) publishes the [single-item feed](../../bin/release-appcast)
beside the DMG. The enclosure points to a versioned GitHub asset. Its EdDSA signature
covers the download. It does **not** authenticate an arbitrary XML response.
Keep the [release process](../../apps/macos/docs/releasing.md#auto-updates) and public feed intact so
older clients can upgrade.

## Proposed protocol

### Choice and identity

Add **Share Installation Counts** under Settings > General > Updates with a matching
`share-installation-counts` config key. On first use of a supporting build, show new
and upgrading users the purpose, fields, destination, retention and a way to turn it
off. Propose an on-by-default switch with Continue and Turn Off actions. Until the
notice is acknowledged, including on dismissal, use the existing GitHub feed without
measurement. Honor a prior off setting before starting Sparkle.

On first enabled use create a UUID v4 in app-local, non-syncing preferences outside
the app bundle and shared config. Persist before sending. One local preferences
domain counts as one installation. Serialize creation across launches. On read or
write failure skip measurement. Never generate a fresh ID per check.

Turning off clears the local ID and stops additions to future checks, including
manual checks. A request in flight can finish. There is no final opt-out ping.
Prior rows age out. Turning on again starts a fresh ID. Replacing the app with
preferences intact keeps the ID. Resetting preferences can split one installation
and copying them can collapse two. Do not attempt to reconcile either case.

### One feed request

[Sparkle 2.9.5](../../Package.resolved) supports a dynamic feed and query parameters
through [SPUUpdaterDelegate](https://github.com/sparkle-project/Sparkle/blob/2.9.5/Sparkle/SPUUpdaterDelegate.h).
[SPUUpdater](https://github.com/sparkle-project/Sparkle/blob/2.9.5/Sparkle/SPUUpdater.m)
appends those parameters even with system profiling off. Its
[global headers](https://sparkle-project.org/documentation/api-reference/Classes/SPUUpdater.html#//api/name/httpHeaders)
also reach notes and downloads. Never put the ID there. Sparkle can
[log a failing URL](https://github.com/sparkle-project/Sparkle/blob/2.9.5/Sparkle/SULog%2BNSError.m),
so a plaintext ID in the query is unsafe too.

1. Retain a delegate in UpdateController. Keep the packaged GitHub URL as the
   unmeasured default. For eligible checks use `feedURLStringForUpdater:` to
   return a complete URL on one fixed first-party HTTPS origin. Build the URL and
   payload together so switching feeds cannot append data to the default URL.
   Never attach data to a custom feed. Leave system profiling off.
2. Proposed wire format is `GET /appcast.xml?m=<base64url envelope>`. Seal only
   `{id, version}` with a standard randomized public-key envelope for the endpoint,
   fresh for each check, independent of release signing keys. Use
   `CFBundleShortVersionString` from the running bundle. Never use the offered
   version or change Sparkle's build comparison. If sealing fails use the default feed.
3. Serve the same XML bytes to everyone, without redirects or cookies. Fetch the
   fixed public GitHub feed server-side with a clean request, following its asset
   redirects there. Share a short-lived cache of the source XML alone. Keep the
   incoming request out of caches and forward no headers, query or referrer.
   Return `Cache-Control: no-store`. Keep notes, highlights, versioned enclosure,
   signature and Sparkle validation intact. Never personalize the response.
4. Drop missing, malformed, duplicate or oversized parameters, invalid UUIDs and
   versions outside the published release list from measurement. Always serve the
   feed. Bound work and drop observations under load. No database dependency on
   the response path, durable retry queue or change to Sparkle's cadence.

If the feed host fails, let Sparkle show its normal error. Propose routing the
next scheduled or manual check to the clean packaged feed after a first-party
transport failure, with a 24-hour cooldown across launches. No extra check or
bypass of signature errors. Prove that failure classification and recovery work
on the pinned SDK before rollout. Keep a server switch to discard measurement
and serve XML alone. A client rollback release can then restore direct GitHub checks.

## Proposed storage and reports

At ingress discard source IP, user agent, headers and query after processing.
Network peers see an IP during transport. Disable request logging and tracing at
the edge, proxy, service and error reporter. Exclude payloads and URLs from
diagnostics. No raw IDs on disk server-side. No location lookup.

Use a service-keyed digest of the ID as the unique key. Keep one row with first
UTC day, last UTC day and last version. On valid receipt upsert in server order,
preserve the first day and let the last accepted check win, even on downgrade.
No check history. Count a received check even if the subsequent download fails.
A lost observation stays lost. Snapshot at UTC midnight before accepting the next
day's writes into that snapshot.

| Daily report for completed UTC day D | Calculation |
| --- | --- |
| Newly observed | Count rows with first day D. No backfill from downloads or pre-rollout checks. |
| 7-day active | Count rows with last day in D−6 through D inclusive. |
| 30-day active | Count rows with last day in D−29 through D inclusive. |
| Version adoption | For each window, group those rows by last version. Show count and share of that window's total. Show no share for an empty window. |
| Release downloads | Snapshot GitHub release DMG asset download counters by release and asset ID. Exclude XML. Use differences between snapshots for daily requests. Flag resets or missing samples as gaps. |

Plot version shares by days since publication. Keep downloads in a separate series
with no ID or conversion rate. Retries and updater downloads can inflate it.
Activity means a check reached measurement. It cannot establish use, unique people
or successful installs. Offline, opted-out and older builds are missing. With
background checks off, a manual check still qualifies if sharing is on. Public
requests can be spoofed. Mark partial windows, outages and rollout dates on reports.

Propose deleting rows after 90 inactive days with a daily purge, excluding them
from backups, and expiring aggregate snapshots after 13 months. Returns after
expiry and digest key resets can count as new. Annotate resets. Restrict writes
to ingestion, reads to the reporting job and audited emergency operator access.
Product reviewers see aggregates alone. Suppress small version groups in shared
reports and combine them into Other to keep totals consistent.

## Tickets and done-when checks

ZEN-1584 delivers this spec. Proposed implementation slices follow.

- **Client and disclosure.** Done when a fresh install and an upgrade both show
  the choice before transmission. Trace Settings changes, relaunch, background
  checks and Check for Updates. Verify the same ID across a signed upgrade with
  a changed running version, no additions after opt-out and no traffic in an
  unpackaged build. Update [README](../../README.md), [SECURITY](../../SECURITY.md),
  config reference, website privacy claims and release notes before enabling.
  Replace the zero-telemetry and GitHub-only promises with the actual data flow,
  retention, limits and opt-out.
- **Feed and privacy.** Done when a staged packaged app follows the existing
  GitHub feed into the first supporting release and then installs the next signed
  DMG via the first-party feed. Compare XML bytes and update UI. Run
  `bin/tests/release-appcast.mjs` and `ReleaseAppcastTests`. Check bad signatures,
  timeout, offline recovery, malformed payload, unavailable store and rollback.
  Inspect captured requests, edge logs and Help > Report an Issue diagnostics
  with a synthetic ID. Fail rollout on retained IPs, payloads or leaked parameters.
- **Reporting.** Done when concurrent retries produce one row and fixed-clock
  tests cover boundaries and expiry. For day D, A checks twice on D at v1 then
  v2, B last checked at v1 on D−6, C, E and F last checked at v1 on D−7, D−29 and D−30
  in that order. If A first appeared today, expect one new, two active in seven
  days and four in thirty. v2 has 50% and 25% respectively. Extra downloads
  change neither figure. Verify purge, access restrictions and gaps.

## Open before implementation

- Product must approve the notice, default and reset semantics for existing users.
- Operations must name the feed owner and host, confirm IP and log controls across
  providers, and approve retention, key rotation and the small-group threshold.
- Validate URL handling, redirects, error redaction and fallback with the pinned
  Sparkle build. If any gate fails, keep direct GitHub checks and measurement off.
