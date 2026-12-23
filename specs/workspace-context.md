# Workspace context and handoffs

Exploratory spec. This proposes a direction and a first vertical slice, not an approved epic or a shipped contract.

## Proposition

ZenTerm already gives agents a way to act in a workspace through the shell: run commands, start and message helpers on connected machines, and put a Page beside the work. The next layer would let agents **leave work in a state a person or another agent can pick up**. The workspace would know what a result belongs to, which version a question is about, and where an answer should go. It would not have to infer any of that from scrollback.

There are two graphs here. They share some references but answer different questions:

| Graph | Example | Owner |
| --- | --- | --- |
| Workspace context | This agent published these two builds; this Page presents them; this request asks for a choice between these revisions. | ZenTerm owns identity, access, lifetime and delivery. Publishers supply task-specific labels and relationships. |
| Task information | These tickets depend on one another; these voice recordings belong to that character. | The source tool or files own the data. The agent can render them in a Page or use another tool to inspect them. |

A ticket dependency diagram can be useful without ZenTerm having a ticket model. Conversely, ZenTerm has to know how to reopen a pending decision even if its presentation is a plain text prompt. Do not infer a need for a graph database, graph canvas, project planner, or generic workflow engine from this model.

## The user experience

I ask Pi to have a helper on Linux try two implementations of a screen. The helper runs the builds and sends Pi the references with `zen`. Pi publishes a comparison in a Page and asks me to pick A, B, or neither. The Page can show the running previews and explain the tradeoff; the request also has a short summary I can read without opening it.

Later I return to Pi's agent card. There is one pending request, not an unread count for every helper. Opening it takes me to the comparison. From there I can inspect the build output in the helper's pane and return to the same question. If B has changed since the request was made, I can still see why Pi asked, but I can't submit the old choice as a decision about the new build. Pi can issue a new request with the new references. If Linux is offline, the request still says what it was for and which parts are unavailable.

I choose B in a ZenTerm-owned control. The result is recorded before the UI reports success. Pi can read the decision and its subject references without me pasting anything. If Pi is gone, ZenTerm shows that the answer has no live recipient. It does not forward it to whichever process now occupies the pane. I can go back to the work without keeping the comparison open.

This is the first slice. A planning Page that combines several helpers' findings, or a Page with audio takes, should be achievable with the same primitives. A sign-in is a separate existing handoff: it uses a human-only float and callback, not a Page decision or a grant of permission.

## Starting point

- The [control protocol](../docs/control-protocol.md) already covers helper coordination and remote calls, Page opening and inspection, parent-scoped waits, and `window.zen.send`. The bridge delivers Page-authored JSON to a waiting or eligible parent; it is not a durable decision record and does not establish who clicked a button.
- The [Page architecture](../docs/architecture.md) already separates rendering and navigation from the Page's pane record, supports served folders and remote forwarding, and lets ordinary Pages outlive their parents. None of those lifetimes guarantees that a scratch file, process, or URL is still usable.
- The [Agent work spec](agent-work.md) supplies a place to find an agent's runs, links, and pull requests. Its named work rows can be replaced, and much of its state intentionally follows the agent. Reuse those views and references where possible. Do not hang a recorded answer on a replaceable work row or extend the lifetime of every work row to keep answers alive.

## Proposed model

Start with a workspace-scoped set of records and typed references. Expose task-scoped slices, not a dump of every workspace or conversation.

```text
Agent instance ── publishes ──> Result revision ── resolves to ──> pane / run / file / URL
       │                               ▲
       └── requests ──> Handoff ── subjects ──┘
                           ├── presented in ──> Page (optional)
                           └── answered by ────> Decision (optional)
```

| Record | Minimum semantics |
| --- | --- |
| Agent reference | Identifies the **agent instance**, not its provider, display name, pane slot, or current foreground process. Resolve to a live route only through a verified binding. Prove that existing identities can do this across restart before adding a new identity. If they cannot, keep the record but do not rebind it by guesswork. |
| Result reference | Publisher, display label, locator, and a revision or generation. A replacement under the same work name is a different revision. Machine-bound locators carry machine identity. Use an existing versioned reference where one fits. Do not use a mutable URL or branch as a version. |
| Handoff | Stable ID, requester and answer owner (the same instance in v1), short question, a bounded list of choices, exact subject revisions, optional presentation locator, and state. No workflow or transcript is required. |
| Decision | Handoff ID, selected choice, subject revisions, and source of the action. Native responses are distinct from Page or agent messages. One accepted response per handoff; retries return the recorded response rather than creating another. |

A result's *availability* is separate from a handoff's *validity*. A disconnected server is unavailable, not proof that a result changed. For the first slice, suspend answering if required subjects cannot be verified, and explain why. A running server can change output without its URL or process changing: the first slice must use immutable output or a versioned build with a trustworthy generation check. A publisher-supplied label on a mutable preview is not enough. Unsupported previews can still be opened as ordinary Pages, without a revision-bound decision.

Handoff states: `pending`, `answered`, `superseded`, `withdrawn`. Requester termination does not erase a pending request; it affects routing. Closing or hiding the Page does not change the state. A waiter timing out does not change the state. A completed decision stays attached to the revisions it named, even after a new request supersedes the work. Superseding an unanswered request and accepting an answer must be serialized by the same authority; whichever wins determines what the other observes.

### Authority and persistence

For the prototype, make the originating ZenTerm app the single writer for the handoff and decision. Persist a small local record keyed by the workspace's stable identity; validate that identity and its removal lifecycle first. Use the same control routes that reach that app from connected agents. No new server-side store, offline writes, or cross-client synchronization in the first slice. If the origin can't be reached, a remote writer gets an unavailable error, not a claim that its write was queued.

Do not serialize live waits, verified routes, or Page tokens as if they were durable. After relaunch, resolve locators and check identities again. Keep the question and decision independently of the Page, but do not copy HTML, terminal output, or credentials into the handoff store. Pending records must be dismissible; bound completed records and define workspace deletion and cleanup before general release. Keeping a Page as a reusable tool is a later, explicit action, not a side effect of saving a decision.

## Protocol and trust

Candidate operations, not wire names:

| Operation | Contract |
| --- | --- |
| Publish | Caller publishes a request with immutable subject references and an optional Page. Validate identity, workspace membership and reference access. A client request key makes a retry return the same record. |
| List / inspect | Return the records visible in the current scope and their typed references, status and availability. Agents with another task should not get another workspace's state by guessing IDs. An ID is not a capability. |
| Withdraw / supersede | Requester may end its own pending request or replace it with one naming new subjects. The old ID never starts pointing at new subjects. |
| Answer | A ZenTerm-owned surface submits the request ID and expected subject revisions. Recheck validity in the owning store when recording the answer. A Page may propose a choice, but it cannot call this transition. Start with native choices only. |
| Read / wait | The verified requester can read the recorded result before or after registering a wait. A wait is a convenience, not a delivery guarantee. Consume by decision ID; no claim of exactly-once downstream execution. |

Keep `window.zen.send` for Page data. Don't elevate it based on origin, markup, or apparent clicks. Reuse the existing protections for human-only Pages; do not surface their contents through context queries. The decision conveys a selection about named work, not permission to run a command, grant access, merge, or sign in. Those actions retain their own controls. Start with pull/wait delivery; don't add automatic terminal injection, callbacks to arbitrary URLs, or cross-provider session migration to this slice.

## Declared Page methods

A second candidate slice, independent of the handoff records above. Today an agent drives a Page with `page.eval`, so only the agent that wrote the Page knows what to run. A Page that **declares its methods** can be driven by an agent that did not build it, or by a person from the shell, without reading its source. That is what a kept tool needs: the session tracker in thread 6 is useful to the next parent session only if that session can find out how to report to it.

This is the agent-to-Page direction. `window.zen.send` stays the Page-to-agent direction, and neither replaces the other.

| Part | Contract |
| --- | --- |
| Declare | Page script registers named methods, each with a one-line description and the shape of its arguments. Only where `window.zen` exists today: a main frame under a served folder or a loopback host. A declaration belongs to the loaded document. A reload or a navigation clears it, and nothing persists it. |
| List | `zen` returns the methods the page shown declares now, with descriptions and argument shapes. A Page that declares none answers an empty list, not an error. |
| Call | `zen` names a method and passes JSON arguments. ZenTerm checks that the method is declared and that the arguments parse and fit the size cap `window.zen.send` uses, then runs it and answers with the method's JSON result or its error. A call to a method the document no longer declares is refused by name. |

Candidate operations, not wire names. Under the hood a call is a scoped `page.eval`, so it has the same reach and no more:

- **Same callers.** `PageCallerScope` and the relayed caller scope decide who may list and call, as they decide who may eval. A method name is not a capability.
- **Same refusals.** List and call are refused on a page float while it is open.
- **Not a person's action.** A call is script. It cannot answer a handoff, and a Page cannot treat one as a click. Decisions keep their native control.
- **The Page owns the language.** ZenTerm does not define method names, a catalog of Page types, or what a method means. It carries the declaration and the call.

Leave out of this slice: calls from one Page to another, palette entries or shortcuts for methods, events pushed from ZenTerm into a Page, and argument validation past JSON shape. Palette entries belong with tool promotion, once a Page can be kept.

Done when a new parent session can open a tracker it did not build, list its methods, and report what is in flight and what is blocked through calls alone, with no read of the tracker's source and no `page.eval`. Compare the agent's effort against the same session using `page.eval` and a paragraph of instructions. If the instructions cost about the same, keep `page.eval` and drop this.

## Build in steps

1. **Record a real handoff with what exists.** Take a comparison from current work. Run one helper locally and another on a connected machine, publish a scratch Page, and use `zen` to exchange findings. Exercise both `page.wait` and returning after the wait has ended. Close the Page, move a pane, replace a build, and disconnect the helper. Done when we have the observed points where the agent or person had to reconstruct context, and know which existing IDs survive which transitions. If all the friction is finding the pane, fix navigation first.
2. **Prove identity and validity without a new UI.** Build the small record and state machine around two immutable result references. Exercise answer versus supersede, retries, wrong requester, caller replacement in the same pane, and restore with an unavailable machine. Done when the same decision can be read after both an early response and a restart, and an old or unverified subject cannot be accepted. Unit-test the state transitions with injected dependencies. Don't make a distributed store to pass this gate.
3. **Expose one end-to-end handoff.** Add the scoped CLI operations and one native way to find and answer a request from the existing agent/work surfaces. The Page is optional. Teach the agent guide one comparison workflow: run, publish, wait or read, continue. Done when someone can return after closing the Page, find the request, inspect the right result, answer, and return to the requester without copying a pane ID, URL, or branch. Show the path in a manual runbook; validate the protocol independently of the views.
4. **Try a second domain before generalizing.** Run a planning session with several helpers or review a set of media takes. If both can publish different Pages against the same contract, try a bounded context query from a second authorized agent: what work and decisions are relevant to *this* task? Add explicit links that the workflow demonstrates a need for. Consider resumable Pages, reusable tools, reassignment or multi-client ownership only once there is an observed failure the simpler model cannot address.

At each gate compare with a shell, a Page and a short message. Count manual lookups and explanations, time to resume after interruption, wrong-version answers, and agent effort to build the interface. The bet is not that every task deserves a custom UI. It is that an agent can leave a usable result and a specific question without making the person reconstruct the relationship between them.

## What this would open up

- **Pick up work from another agent.** Instead of forwarding a transcript, give a reviewer two result references and the decision that selected one. One `zen` query can return the publisher, revision, decision and available locators for that scope. The reviewer can open the diff or ask the publisher a question using tools it already has. A reference does not grant access to the referenced file, Page, or machine.
- **Return to work through more than one path.** From a pending question, get to its results; from a result in the agent card, see the questions that still refer to it. These are two projections of the same relationships, not two lists that agents have to maintain. Add a visual graph only if the relationships stop being legible in the existing surfaces.
- **Keep the tool without keeping the session.** If a scratch comparison earns repeat use, let the user promote its source to a workspace-owned location, name the entry point, and reopen it without the original agent. Reopening must not restore the old agent's authority or connect to an old decision channel. First find out which Pages people reopen and whether the source is portable; saving a URL to a dead helper is not promotion.
- **Make more kinds of interfaces without multiplying pane types.** A Page could gather a proposed ticket order, show a visual diff, or collect notes on voice takes. Add typed Page-to-agent messages or a native confirmation bridge only when a use case needs more than data plus a native choice. Keep presentation logic in the Page and ownership, recovery, and the meaning of a recorded decision in the host.

## Discussion threads: agent-made panes

These threads are separate questions to revisit, not a build plan or a set of commitments. The decision handoff above explores one of them.

> What capabilities would make it easier for an agent to construct exactly the pane you need, without us having to anticipate what that pane is?
>
> 1. An established lifecycle for temporary agent-created interfaces.
> 2. A reliable, permissioned communication channel between a page and its owning agent.
> 3. Structured delivery of human decisions back to the agent.
> 4. Workspace-aware storage for interfaces that should survive a session.
> 5. Explicit ownership between an agent, its processes and its presentation surfaces.
> 6. A way to promote a useful temporary interface into a reusable workspace tool.
> 7. Clear privacy and permission boundaries around human-only interactions.
> 8. Consistent discovery and recovery of the work an agent has left for you.

### 1. A lifecycle for temporary interfaces

Imagine asking an agent to make an import faster. It opens a pane with before-and-after timings, a few inputs you can tweak, and a chart that updates when you rerun the benchmark. ZenTerm didn’t need to invent a benchmark pane. The agent made the interface this task called for.

Now you hit Escape. Did you end the benchmark, throw away the interface, or just get it out of your way? Later the agent exits. Does the pane disappear even if you’re looking at it? If you come back tomorrow, is there anything worth opening?

ZenTerm already has pieces of this: agent-owned pages, floats that close when their agent exits, and some pages that can outlive their parent pane. Those rules answer *when a pane closes*. They don’t answer *what happens to work you haven’t gotten to yet*.

I’d start with three separate actions:

- **Show** puts the interface on screen. Hiding it changes where it is, not whether the work continues.
- **Leave for You** is an explicit handoff. The agent says what it’s leaving and why. The item can remain after the agent exits, but the interface is only reopenable if it can still run. A dead dev server shouldn’t masquerade as a working preview.
- **Discard** ends the interface. It isn’t a side effect of looking away. And an agent exiting shouldn’t pull a pane out from under someone who’s using it.

The default should still be temporary. An agent might make five scratch interfaces to get one thing right; you shouldn’t inherit five tabs or five inbox entries. But the agent should be able to leave behind the one that matters without pretending it’s a permanent workspace tool.

The test I’d use: **I can ignore an agent-made pane without losing work it meant to hand me, and without having to clean up work it didn’t.**

The choice I’d explore next: when you close an ordinary agent-created pane, should it mean **“put this away”** or **“I’m done with this”**? My lean is that Escape hides a float, Close ends an ordinary scratch pane, and closing the *view* of an explicit handoff doesn’t discard the handoff. That gives the everyday controls familiar meanings without making the pane the only copy of the work.

### #2: Let a pane ask its agent to do something

Take the benchmark pane from #1. You change the sample size to 500 and click **Rerun**. The pane should be able to say “Requested,” then “Running” once the agent starts it, and finally show the new result. If the agent has left, it should say so instead of leaving you with a spinner.

ZenTerm already has `window.zen.send`. Today it can satisfy a live `zen wait` or, for an eligible parent, queue a message as terminal input. That’s enough for a one-shot signal. For an interface you’ll use more than once, the missing piece is **knowing what happened to this request**.

I’d try one request and a matching reply before building a general message bus:

- **ZenTerm owns the route.** A Page can reach its owning agent instance, not pick an arbitrary pane or talk to whatever process takes the owner’s place. A reply goes back to the Page that asked, not to a different document it navigated to.
- **The agent and Page own the language.** They agree on what “rerun with 500 samples” means. ZenTerm doesn’t need a benchmark API, a form builder, or a catalog of actions.
- **A request is not permission.** The Page can ask for a rerun; it can’t bypass a permission prompt or claim the person authorized it. That’s the line between this and #3: Page code can send a request whether or not anyone clicked.

The choice I’d put in front of us: **should this interrupt a busy agent, or wait until the agent is ready to handle it?** My lean is to start with a small queue for the live owner. A click between waits shouldn’t vanish, but a Page shouldn’t get to interrupt its agent by default. The UI can say “Requested” without pretending work has started.

### #3: Give the agent a decision, not a transcript

An agent makes a pane comparing two implementations. You try both, go to lunch, then come back and choose B. The agent should get **“Drew chose B from these two builds”**, not a chat message that says “go with the second one” and leaves it to reconstruct what you meant.

The split I’d keep: **the Page makes the choice understandable; ZenTerm records what you chose.** The agent can design the comparison however it wants. ZenTerm provides a small native control with **Choose A**, **Choose B**, and **Neither**. The question still makes sense if the Page is closed. The answer is there when the requesting agent comes back to read it, even if it wasn’t waiting when you clicked.

Two boundaries make that useful:

- **The answer refers to the work you saw.** If B is rebuilt after you inspect it, the agent asks again. If the Page just rearranges the preview, your choice still stands.
- **A decision isn’t blanket permission.** “Use B as the direction” doesn’t mean “merge B.” And unlike the channel in #2, Page code can’t submit the choice on your behalf.

The design question: **how close can the decision feel to the custom pane without making the Page the authority?** I’d try a native decision strip alongside the comparison, not a separate confirmation dialog. You inspect and choose in one place, and the same question is reachable later without reopening the pane.

### #4: Reopen the work, not the browser session

You come back tomorrow to the benchmark comparison. The agent is gone, but it saved the chart and the two sets of measurements. You should be able to reopen **that comparison** from the workspace without restarting the agent or finding the files yourself. If the pane also showed a live preview whose server has stopped, the saved results should still open and the preview should say what’s missing.

I’d make the durable thing **a workspace record for this instance of the work**: what it was for, where the interface lives, and which saved inputs or results it showed. ZenTerm doesn’t need to preserve the WebView, its credentials, or the old agent connection. And opening a saved item shouldn’t start a process or substitute a different checkout behind your back.

The design question is **does the workspace own the files, or just remember where they are?** I’d start with references to files the agent saved on purpose. Then try deleting the worktree. If losing the chart at that point breaks a workflow people care about, that’s a case for a **Keep Snapshot** action, not a reason to copy every Page by default.

That’s distinct from #6: **reopen this comparison** versus **run this comparison tool on new inputs**.

### #5: The pane is not the owner

Pi asks a Linux helper to run two builds and opens a comparison pane. You move the comparison beside another agent, close it while a build is running, then reopen it. None of that should change who can update the comparison, stop the build, or receive your answer.

I’d separate three relationships:

- **Who started the process?** That tells ZenTerm who can manage it and what should happen when that owner exits. Showing its output in a pane doesn’t give the pane control over it.
- **Who maintains the interface?** Pi can update the comparison without owning the helper’s processes. A second pane can show the same results without becoming another owner.
- **Who asked the question?** The answer belongs to Pi’s request, not to the helper that produced the build or to a new agent that takes Pi’s place.

The test I’d use: **closing the comparison doesn’t kill the build, and stopping the build doesn’t erase the comparison.** That doesn’t mean every process should run forever. It means the process’s lifetime should come from how it was launched, not from where someone happens to be looking at it.

The design question: **when an agent leaves, what does it mean to keep its work?** I’d start by letting the workspace keep the result without inheriting the ability to act for the agent. If you want to keep a live preview running too, that’s a separate choice about the process. Don’t make **Keep This** silently mean both.

### #6: Keep the tool, not the session

The benchmark comparison was useful enough that you want it for the next regression. You don’t want yesterday’s chart or yesterday’s agent. You want to open the same interface, give it two new result files, and compare them.

I’d make **Save as Workspace Tool** a choice the person makes. The agent can prepare what’s needed: the interface source, an entry point, and a description of the inputs. The workspace keeps that package, not a bookmark to the helper’s localhost URL. Opening it starts a new instance with fresh inputs and no access to the original agent’s messages, permissions, or decisions.

The important distinction from #4: **saving work preserves what happened; saving a tool preserves a way to do it again.** If you revise the tool next week, yesterday’s comparison is still yesterday’s comparison.

The design question: **does a workspace tool need to run things, or just make things you already have easier to work with?** I’d start with a tool that takes two files you choose and renders a comparison. If you later want it to run the benchmark too, make that a separate capability the user can see and grant, not something the Page inherits because its creator could run commands.

The test: close the original agent and remove its scratch folder. Can you find the tool in the workspace and open it with two new files, without asking an agent to rebuild it?

#### Existing workflow: a live session tracker

Drew has used Pages for live parent-session trackers since Pages began: **what’s in flight, what’s blocked, how we’re doing against the goal, and what follows.** The tracker itself is not the experiment. The question for #6 is what has to be recreated across sessions and what would be worth keeping.

I’d save **the tracker**, not the session. Open it for a new parent session and it starts with that session’s goal, scope, and measures. The parent owns the plan: it updates what’s underway, what’s blocked and on whom, and what it thinks should happen next. The tracker renders those updates. It can show observed facts, like a test run finishing, without mistaking that for a judgment that the goal is met.

Look at the trackers already in use before choosing a format. What repeats: building the view, explaining what to report, connecting it to the session, or keeping the data current? Preserve the part that repeats without forcing each session to use the same goals or metrics.

The test is your next parent session: **can you open the tracker you already kept, point the parent at it, and get the view you want without asking it to build another one?** For this tool, the agent is still needed to report on the work. It’s no longer needed to build the interface.

### #7: Let the agent know what happened, not what you did

The Mavericks hub tells you the next playtest build is ready, but its download needs a sign-in. The agent can ask you to sign in. It doesn’t need to see your password, watch the login Page, or receive the callback URL. It needs to know whether the download can proceed.

I’d draw the boundary at the handoff: **the agent can request a human-only step and get back its outcome. It doesn’t own the surface where you do it.** An agent-authored Page can explain why it needs you, but the private step takes place in a separate surface. Hiding a field from `zen pane read` doesn’t make it private if the Page’s own JavaScript can still read it.

ZenTerm already refuses some forms of inspection on Page floats. The next question is what crosses back: **Completed**, **Canceled**, or **Still Needs Sign-In** may be enough. Don’t copy the private Page, its storage, or what you typed into the agent’s view or into a saved workspace tool. And don’t promise an operating-system sandbox if we’re only controlling access through ZenTerm.

The design question: **what’s the smallest useful receipt?** Start with “the thing you were waiting on is ready,” not a record of how the person made it ready. If the agent needs access to the downloaded file, grant access to that file, not to the browser session that got it.

### #8: Pick up where the workspace left off

You open Mavericks the next morning. The parent agent is gone. You want the project hub, the playtest build it left you, and the one thing it wanted you to check. You shouldn’t have to remember the tab name, search scrollback, or ask a new agent to reconstruct the evening.

I’d give those things two routes back. **The hub has a stable place in the workspace** because you open it whether or not anything needs your attention. **The playtest shows up as something left for you** because the agent handed it off with a reason: “Check the answer and impact lettering in this build.” Opening it takes you to that build or tells you why it’s unavailable. It doesn’t swap in whatever build happens to be newest.

The agent card can show the same handoff while the agent is around. But when the agent exits, the workspace should still be able to show it. That doesn’t mean saving every run, scratch Page, or green test result. The distinction is **what the agent did** versus **what it meant you to come back to**.

The design question: **do you need an inbox, or just a way to see what’s waiting in the workspace you opened?** I’d start with the workspace. The test is whether you can sit down cold, find the hub, and know what to do next without opening a terminal transcript.

## Decisions to make before an epic

- Which existing identities survive a process restart, a pane move, a helper on another machine, and an app relaunch? Which should *not* survive?
- What is the smallest trustworthy version check for artifacts people actually review? What do we refuse to attach in v1?
- Where is the originating workspace record stored and removed? What can a connected client see when that origin is offline?
- Which existing agent/work surface can show a request without a second inbox or conflating requests with run failures?
- Who may call a declared method on a Page kept as a workspace tool, once the agent that built it is gone? The opener scope has no answer for a Page with no live opener.
- Can the second agent find the right result from explicit references, or does it need the primary agent to curate a narrower task scope? Do not default to sharing a transcript.
