# First launch: welcome to ZenTerm

**One workspace for you and your agents.** Show someone how to follow real development work, step in when an agent needs them, and ask for something they can use beside the conversation. Then let them connect the agents they use. Someone who wants a shell can go straight to it.

## Reference

Run `docs/specs/onboarding/preview` from the repo root on a Mac with ZenTerm. It stages a local copy in `.build/onboarding-preview/` and opens a page in a new tab. The [interactive reference](onboarding/index.html) is the agreed sequence, composition and motion study. Its setup controls and terminal are simulations. **Do not ship the prototype as the onboarding UI.**

The reference uses the app icon, agent glyphs, Markdown parser and 2.1 release notes from this tree. The tracker is a snapshot of the `spec/zen-doc` kit and sample data at `95d30dd80`, adapted to an embedded scroll area. Inter Regular and Semibold come from the website, with the [Inter license](onboarding/OFL.txt). No website checkout, separate branch, server process, live agent or network connection is needed.

Use this spec for behavior and the native components for appearance. If the HTML differs from a real picker, row, control, shortcut or tool capability, the app wins. See [positioning](../product/positioning.md) for the voice.

## The flow

A full-window surface, not a modal, a marketing page or a miniature window inside the window. A welcome followed by **six steps**. No separate lesson on tabs and panes, keyboard quiz, setup prerequisite, theme choice, or completion screen.

| Step | Title | What the person can do |
| --- | --- | --- |
| 1 | Workspaces and machines | Move between local and remote workspaces, then between tabs in one workspace. |
| 2 | Keep tools close at hand | Open lazygit, switch to Scratch and dock Scratch. |
| 3 | Find your way around | Search workspaces, agents and commands. |
| 4 | Follow your agents | Visit a conversation, open a helper and answer a request for attention. |
| 5 | Ask your agent for a page | Switch between Markdown, a dev app, a tracker and component designs beside the request. |
| 6 | Connect your agents | Opt in per agent or enter ZenTerm without connecting any. |

For the first onboarding release, show the full welcome once to everyone, including existing users upgrading with a saved layout. Track completion of this onboarding version, not whether ZenTerm has launched before. An ordinary app update does not reset it.

Save the current step on entry. Closing the window or quitting before Get Started returns to the welcome. After Get Started, resume at the last step on the next launch without replaying the splash. Only Skip Setup or finishing marks this version complete.

Only Continue and Back change steps. Demos don't gate progress. Skip Setup leaves from any of the first five steps without applying setup. On the last step, Start Using ZenTerm works with nothing selected. With a selection, the button names the consequence: Connect and Start Using ZenTerm. Skip dissolves into the normal session. On successful finish, hold the finished icon, **You're ready.** and **One workspace for you and your agents.** for 1.15 seconds. Release the mark into outward-moving particles as the window dissolves into the session. Keep the copy still. No ribbons or repeated entrance. Reduce Motion holds the static composition and closes without animation. Skip and continuation after a setup failure bypass the resolution. Restore an existing user's session as they left it. With no session to restore, open a terminal in the user's home directory. Replay returns to the session it was opened from. No workspace prompt, automatic agent launch or success screen.

### Welcome

Center the production icon and type as one composition. On light themes, use the production tile’s silhouette with a dimensional light surface and the trace’s accent for the mark, from the soft resolve through the finish. Clip the light sweep to that silhouette. On light themes, sparks fade before reaching the stroke and reappear clear of it on release. Dark themes use the production artwork. Show **Welcome to ZenTerm**, then **One workspace for you and your agents.** A dimensional **Get Started** button waits for a click or Return. No timeout and no other action required. The workspace loop must not start behind the welcome.

- Particles converge along the four growing strokes of the mark as two ribbons meet behind it. The trace and the icon share the production mark's contour and tilt as the icon resolves around it. The icon settles with a small overshoot, then catches one diagonal glimmer and a highlight on the upper corner.
- The title and subtitle follow the icon. The button arrives last. Hold the finished composition. Keep the ribbons and halo at their final size throughout. Keep the meeting point fixed behind the icon. Draw the strands inward from both window edges at staggered speeds so they meet as the mark forms. Vary the curvature across strands as they drift, without a separate vertical bounce. At rest, slow, low-amplitude waves and particles changing brightness, not a repeated entrance. Let the background extend behind the text without a visible cutoff.
- Get Started dissolves the composition. Carry the accent glow into the workspace entrance and let it fade. No persistent splash effects on later steps.

### Shared layout

Center the heading, example and any selector together in the space above the footer. When the group is taller than that space, scroll from its top. Workspaces, Tools, Agents and Pages share one glassy app surface. The sidebar and tab strip sit on that surface. Only panes have individual borders. A drawer opens from its edge, with the adjacent pane yielding space. With Reduce Motion, show the resulting layout without sliding.

One title above a short, tightly spaced subtitle, then the example. Keep the two close, with a larger gap below the subtitle. Place every example selector **below** its graphic. Keep the stage and selector in place when changing examples, even if the content is shorter or the page scrolls. No branded header. The footer has no divider: Skip Setup at left, six centered progress dots, Back and the primary action at right, all on one vertical center. The footer stays put during transitions.

Inter belongs to onboarding headings, supporting copy and primary actions. Use the native fonts inside the examples. Carry the icon's background-based surface, soft accent tint, highlight and pressed depth through Get Started, Continue and the final action. Keep secondary controls quiet. Theme the halo, ribbons and shadows from the active accent, not ANSI blue. Use [the design system](../design-system.md) for chrome. Introduce scoped tokens for the welcome type, dimensional action and bespoke motion rather than changing buttons across the app. Bundle Inter with its license and include its notice if distributed.

The reference is a wide composition. At narrower sizes preserve reading order, usable controls and real component sizes. Reflow rather than shrinking text, stretching screenshots or clipping actions. Support keyboard navigation and accessible names, focus and state for every action. Don't steal focus on an automatic change.

## Demonstrations

Aim for 3.3 s between automatic moves inside a demo, including the cue. Let active typing and page rendering run longer rather than cutting them off. Leave at least 1.3 s after the last output before moving. Use the native press, spring and slide timings. The tours never advance onboarding.

Pointer position and movement never pause a tour. Keep normal hover styling. A press anywhere in an example, a choice, scrolling or keyboard input pauses its automatic moves. Wait through the press or drag and a reading beat of inactivity, then give the example a full interval. Renew the pause on further input. Hold while hidden, under Reduce Motion or VoiceOver, or while the keyboard is in the example. Focus left by a click is not keyboard navigation. Pickers stay manual.

### 1. Workspaces and machines

Show the workspace sidebar on the left, the selected layout on the right and clickable tabs under the panes column. Group Pulse and Docs under this Mac, Pulse API and Infrastructure under a Linux machine connected over SSH. Give each a distinct layout and at least two tabs. The opening view is Claude Code alone, and the dev server of the page it works on opens to its right. These are examples, not real folders or hosts.

One app frame holds the sidebar, the panes and the tab strip, as ZenTerm's window does. It is a see-through surface with a soft shadow and light along its top edge, all from the theme. Only the panes have borders. It has no traffic lights and no outline around the sidebar or the tab strip. `SampleStage` draws this frame, and Tools, Agents and Pages use the same one. Center the heading and the frame together in the space above the footer. When they don't fit, start at the top and scroll.

The frame, the sidebar and the tab strip never move or resize when a tab, a workspace or a terminal's contents change. A terminal that outgrows its pane scrolls by whole rows.

Claude Code is asked for a change first. The dev server then slides in as a right drawer while Claude Code's pane yields width, with its text at the same size. The server prints the pnpm script, the Next.js version and addresses, then Ready. It compiles the change, and Claude Code answers. The tour reaches Pulse API, where Pi creates a persistent horizontal split. The new shell runs the test watcher after the split opens. Neither second pane is open the first time its tab shows. The drawer toggle can hide and restore the server. At compact widths the server stacks below Claude. Every other tab has one short activity of its own. A tab left behind finishes, and never plays again.

Changing workspace moves **only the panes vertically**, entering from below for a later row and above for an earlier one. Replace the tab labels in place. Remember each workspace's selection. Changing tabs moves only the panes horizontally, entering from the direction of the new tab. Never move the sidebar or tab strip with the panes.

After the entrance, alternate a tab move with a workspace move between this Mac and the Linux machine. Visit all four workspaces once rather than cycling between the same two. Automatic and manual moves use the same speed. Resume from the user's selection.

### 2. Tools

Fade the subtitle and its keycap out as a unit, then fade the next pair in without a pause. On lazygit, show Settings → Tools with the current Settings shortcut. On Scratch, show the current Open Scratch shortcut. Omit an unbound keycap and point to the toolbar when Scratch is unbound. Dock Tool has no keycap. Cycle from lazygit to floating Scratch, dock it for a full interval, then restore it from the toolbar before returning to lazygit. Keep settled output between cycles. Wait for the last Scratch prompt and a reading beat, then cue the Dock button in the float header, press it and dock on release. Apply manual choices at once. Restore minimized Scratch before docking it. Do not reopen a closed tool without a request. Use one normal pane border, a faded conversation behind the float, a bottom tab and the toolbar buttons. The choices are **lazygit**, **Scratch**, **Dock Tool**.

- Lead with a recognizable lazygit example. Selecting a file changes the diff. It is an example custom command, not a bundled program.
- Scratch is the built-in shell. Minimize into the associated toolbar icon and restore from it. Preserve the tool's sample state. Switching tools overlaps the two scale animations. Do not swipe the whole scene.
- Dock Tool demonstrates Scratch moving into the layout beside the terminal. Resize the other pane without distorting its text. Do not imply every custom tool can dock. Use the real header controls and tool eligibility rules.

### 3. Pickers

Commands (first), Workspaces and Agents share a stationary picker frame at native size. Show the active shortcut alongside a short explanation. Use realistic rows, machine groups, status glyphs and footer hints. Support typing, arrow navigation, Return and empty results within the sample. Clear the example response when the query changes. Never dispatch real commands.

Switching picker keeps the frame and controls anchored. Glide the segmented selection and row highlight, ease the shortcut and placeholder between values, then stagger the results. No page swipe, transient scrollbars or second vertical movement at the end.

### 4. Agents

Use the same sidebar, conversation and tab geometry as Workspaces. Each parent has a tab. Sidebar and tab selection agree. Selecting a parent slides the conversation horizontally. Selecting a helper brings its parent's tab forward and opens the helper in a float over it. Minimize back to the same parent. Use the real working spinner everywhere, and the real done and blocked dots.

Start on **Build the status page**. Claude delegates **Test outage alerts** to Pi. Open the nested helper in a float, let it report, then minimize to Claude. **Write the API spec** finishes. **Deploy to staging** blocks on approval. Update sidebar rows and tab indicators together. A Needs You toast enters at the top right **inside the example**, not in the host window. Its Switch action and the final automatic move both go to the waiting agent and remove the toast. Give it a full interval to read. On manual selection, skip to the remaining visit to the waiting agent. Respect a dismissed notice until it returns. Do not restart completed visits or interrupted helper scripts.

The toast stays gone on the blocked conversation. It returns when leaving that conversation. Dismiss clears it without switching and allows it to replay after 4.2 s elsewhere in this demo. This is a staged illustration of optional attention notices, not a change to the user's toast settings or notification permissions.

### 5. Pages

Tour Markdown, Dev App, Tracker and Design in order. Wait for the page to paint and the final agent reply, then give the reply 3.5 s to read. Cue the next segment. Give a settled conversation 5.5 s from page paint, including after Back or Continue. Give it the full interval when a hold ends. Resume from the selected example after interaction with the selector or page, keeping its live state.

The request is half the illustration. Keep the agent conversation on the left and its usable result in a page on the right. Emphasize that an agent can make a page for the task or open an existing file. The four examples are not a menu of supported formats.

1. **Markdown**: render Folio’s recurring payment guide with a Mermaid diagram and syntax-highlighted repeat rules through the app’s Markdown path.
2. **Dev App**: open Folio on Morrow Studio’s Juniper card. Fill the pane with the running app. Show and hide fictional digits, freeze the card, change the balance period and schedule rent. Confirming changes the calendar, transfer count and total in memory.
3. **Tracker**: show the recurring payments rollout using the local zen-doc tracker kit with filters, helper progress and dependencies.
4. **Design**: open a pannable canvas on Folio’s Studio card with neighboring artboards visible. Navigate between Overview, Cards, Payments and Schedule, zoom, fit or use the grid. Juniper, Cobalt and Aubergine change all four artboards together.

Share the card, foil artwork and bundled Inter faces across the running app and artboards. Folio keeps its own colors in either theme. No financial services, stored account data or external resources.

Start each conversation alone at full width. Type the request, show the agent reading and writing files, then opening the page. Wait for the command and the first paint. Slide the populated drawer in at its final width as the conversation yields space. At compact widths the page slides over the conversation below its header. Keep the selector in reach. Switching examples moves the pair together and preserves each page’s state. Keep the title, selector and footer still. Use deterministic bundled content; do not fetch a branch or a user's repo at runtime. Keep page navigation and messages inside the demo.

### 6. Connect

Show how agents compose a task through zen. Claude types seven commands in a stationary glass terminal. Wait for the server to print Ready. Run a named curl probe with `--wait`, then start Pi as `qa` on the same service. Run a Codex diff review as a process and ask Antigravity to check the API docs through `zen agy`. Send Pi a timeout test. Show the outgoing message after submission, then Pi’s reply. Collect the results with `zen pane read --pane qa --since-task`. Claude reports the 200 and 504 responses. Keep the commands, messages, server and report local and inert.

Align two glass shells behind Claude. The curl shell gives way to a glass group of native rows, one per agent as the work starts. Only Claude has the accent edge. Keep the server log through Pi’s reply and the read command. Retire each rear shell before its replacement appears. Wrap the command by word and quoted task before typing. Keep the cursor at the insertion point. Reduce Motion shows the settled report, agent rows and Claude’s conclusion. Center the title, subtitle, examples, agent choices and caption as one group above the footer. A message under a row grows the group downward, and the title and the rows above it stay in place. A window too short for the group scrolls it.

Show Claude Code, Pi and Antigravity (beta) from the managed agent list. Explain that setup adds ZenTerm instructions, does not install the agent, and can be removed in Settings. Do not ask for a shell command. Do not confuse existing integration state with an agent executable being present.

Reading state is non-mutating. New selections are off by default and staged until the final action. Preserve them across Back. Show existing integrations without scheduling changes. An unchecked choice never uninstalls anything. Use the Settings setup path, including its protections for edited files, newer versions and conflicts. Recheck before applying. No silent replacement. No double submission. Surface failures per agent and allow retry of only failed selections or continuation without retry. After a failure the primary action is Try Again, and Start Using ZenTerm takes Skip Setup's place in the footer. The recheck leaves a setup it finds as it is. The step stays open to show one that is edited, outdated, newer or in conflict, and one that is current counts as connected. Preserve successes. Don't run the launch-time updater as a status probe.

## Motion contract

The opening is the most expressive moment. Share easing and rhythm, not identical movements. Timing below is a reference for native motion tokens, not a second source of truth for existing tab or picker behavior.

| Moment | Reference |
| --- | --- |
| Welcome | Mark forms over ~1.6 s. Icon resolves, copy follows, glimmer crosses. Get Started finishes appearing around 3.8 s. Wait for input. |
| Workspace reveal | Sidebar from the left, panes meeting from above and below, tabs arriving in sequence. ~1.25 s of assembly. |
| Step change | Current composition recedes over ~200 ms. Title settles, then the illustration assembles. Stagger elements with the same soft landing. Move the progress highlight, not the footer. |
| Tools entrance | Reveal terminal and tab bar before the tool grows from its button. For swaps, ~340 ms out, ~410 ms in, ~25 ms between starts. |
| Pickers, Agents, Pages, Connect | Picker opens before its rows. Agent list leads the conversation. Conversation leads its page. Agent choices arrive in sequence. |
| Pane movement | Use `Motion.slideSwap` and the existing tab landing curve. The reference uses 280 ms. One axis per change. |

A small expanding accent ring anticipates each illustrated automatic click on its real target. No pointer, sound, focus change or ring under Reduce Motion. A new action settles or supersedes the previous transition. No double entrance, layout jump or late completion that resets selection. Respect ZenTerm's effective Reduce Motion setting: immediate usable content, no looping, particles, spatial transitions or automatic switches. Pause ambient work when hidden. Release timers, observers, animations and example pages on exit.

## Showcase: shared presentation

Onboarding is the first use of Showcase. Build these pieces in the ZenTerm chrome as native views composed in Swift:

- **Shell:** full-window presentation, background, focus transfer and restoration, dismissal and animation cleanup. Accept a content view and optional controls. A single composition can fit the window or scroll when it needs more room. Neither requires a stepper, a footer or a separate welcome screen.
- **Brand stage:** the icon, particles, ribbons, glimmer and glow. The caller supplies the title, supporting copy and actions and chooses the welcome entrance or the finish. The stage knows nothing about the next screen.
- **Shared treatments:** scoped typography, dimensional actions, assembly and transition motion, and a demonstration area for native components with isolated sample data.

Onboarding owns the six steps, navigation, progress dots, persistence, launch policy, replay, example sequences and agent setup. Keep these dependencies out of Showcase. A future What's New presentation can compose one branded page with optional demonstrations and scrolling, without constructing an onboarding coordinator. Release selection, content and when to interrupt the user belong to that feature.

Build only what onboarding uses in this epic. No What's New screen, release trigger, generic page builder, content schema or remote delivery system.

## Model and boundaries

- A window-local coordinator owns welcome, step, direction, example selections, pending integrations and exit. A single navigation path handles Continue, Back, Skip, finish and replay. Do not add sample windows, tabs, panes, agents, alerts or sessions to the live workspace model, persistence, control socket or restoration.
- Every simulated terminal in Workspaces, Tools, Agents and Pages shows work in progress. Blink a theme-colored cursor at the insertion point without shifting text. Give each pane a short sequence that fits its task: a command typed at the prompt, an agent editing a file or a server reporting a reload. Keep related panes in sync. A running process does not show a new shell prompt. Let output settle instead of replaying on a loop. With Reduce Motion, show the settled output and a steady cursor.
- Model each demo as fixture state plus actions, with an injected clock for timed changes. Bind real AppKit views to fixtures and local actions. Separate presentation from live dependencies where needed. Reuse sidebar rows, tabs, pane headers, palette rows, spinner, toasts and toggles at 1:1 size. Don't recreate these in HTML or use screenshots. Use inert transcripts instead of live shells or processes.
- Use the existing `PageSurface` boundary for actual page content. WebKit stays in PageKit. No new external protocol, agent permission, machine connection or background install. Keep file work off the main thread. Use current keymap values for all shortcut hints. Real setup is the only demo-related external write, after consent.
- Use one eligibility rule for all GUI launches. Server and CLI activity alone do not trigger onboarding. Preserve normal workspace restore and terminal focus. No extra shell on completion. Replay lives in Help → Welcome to ZenTerm, not Settings. Start replay at the splash, reflect existing integrations and leave saved onboarding progress and completion untouched. Replay must not reset setup or discard work. No live keyboard monitor should route a demo action into the underlying session.

## Tickets

Each entry is one reviewable change. Keep the first-run trigger disabled until the flow is complete.

1. **Showcase shell and onboarding navigation.** Done when the shell hosts a native composition with or without scrolling and no required navigation, and the onboarding coordinator supplies the six steps, footer and exit. Focus restoration and motion cleanup work independently of the stepper.
2. **Showcase brand stage and welcome handoff.** Done when the reusable stage accepts caller-supplied copy and actions, the icon, particle reveal, idle state, Inter assets and license and reduced-motion alternative are in place, and onboarding starts its first demo only after Get Started.
3. **Workspaces and machines.** Done when local and remote examples remember tabs, both axes are correct and the injected-clock loop pauses and resumes without moving the tab bar.
4. **Tools.** Done when the native pane, tab and toolbar host the two sample tools, with minimize, restore, overlapping swap and Scratch docking.
5. **Pickers.** Done when all three real picker presentations filter sample data, show current shortcuts and transition in place without performing live actions.
6. **Agents.** Done when parent tabs, helper floats, state indicators, automatic switch and contained toast lifecycle agree on selection.
7. **Pages.** Done when all four local results work beside their requests, use the page boundary and cannot send actions outside the demo.
8. **Agent opt-in.** Done when staged choices use the existing setup machinery, including conflict, retry and partial-success paths, and skipping cannot mutate integrations.
9. **Launch and replay.** Done when first launch and upgrades show the welcome, interrupted sessions resume, Skip and Finish persist completion, Help can replay without changing progress, and exit lands in the right session. Update affected docs and the website at shipment.

Unit-test the silent failures: launch eligibility, state transitions, timer cancellation, selection retention, setup consent and retries. Use deterministic clocks and injected dependencies. Review appearance and motion in the native app, not through view-tree assertions. No new live integration scope is assumed.
