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

What would ZenTerm give an agent so it can build the pane a task needs, without ZenTerm having to know that kind of pane in advance? These threads are separate questions to revisit, not a build plan or a set of commitments. The decision handoff above explores one of them.

### 1. Temporary interface lifecycle

An agent makes a benchmark pane with before-and-after timings, inputs, and a chart. It may make five scratch panes before it has one worth showing. ZenTerm should let the person ignore scratch work without inheriting cleanup, and put away work the agent meant to leave without losing it.

- **Show** opens the interface. Hiding it changes visibility, not whether the work continues.
- **Leave for You** is an explicit handoff: the agent names what it is leaving and why. The handoff can remain after the agent exits. If the pane depended on a server that stopped, show the handoff and say the preview is unavailable.
- **Discard** ends the interface. Looking away is not discarding it. Consider keeping an open view in place if the agent exits while the person is using it, with its live controls unavailable as needed.

Open question: does Close mean “put this away” or “I'm done with this”? Starting point: Escape hides a float, Close ends a scratch pane, and closing the view of an explicit handoff leaves that handoff intact. Leaving a pane for someone does not promote it into a workspace tool.

### 2. Permissioned Page-to-agent channel

`window.zen.send` is the starting point. Today a message can answer a live wait or be queued as terminal input for an eligible parent. The question is whether a custom pane needs a more predictable conversation, not whether it needs another way to send arbitrary JSON.

Try the benchmark pane: it asks its owner to rerun with a proposed sample size, then shows started, finished, or failed next to that request. The Page supplies the task-specific data; ZenTerm would bind the channel to the Page and the owning agent instance. A message is a proposal, not a command, a human decision, or a grant of permission. A reply goes to the Page that asked, not to whichever document or agent takes its place.

Candidate first step: one request and its matching reply, with distinct states for accepted by ZenTerm, acknowledged by the agent, and owner unavailable. Try a small, bounded set of pending requests for the live owner so a click between waits is not lost or turned into terminal input. No durable inbox or replay to a new agent. Navigation to another document drops its access; whether a reload of the same interface can recover a pending reply is open. Try this before adding subscriptions, general bidirectional streams, or task-specific message types to ZenTerm.

### 3. Structured human decisions

This is the slice explored in [The user experience](#the-user-experience) and [Proposed model](#proposed-model). The Page can explain the tradeoff, show previews, and let the person try both options. A ZenTerm-owned control records the decision. The requester can read it without a live wait, and a replacement agent does not inherit the answer.

The choice means “use this result as the direction,” not “run this command” or “merge this change.” Bind it to what the person is choosing between, such as two named build revisions, not every detail of the Page that presents them. If one of those revisions changes, ask again rather than carrying the old choice forward.

Open question: can the Page suggest a choice for the native control to confirm, or should the control present all choices itself? Start with the native control naming the choices and subjects, so the question can still be understood without the Page. Try a bounded choice before free-form replies, edits, or approvals.

### 4. Workspace-aware storage

Start with reopening one instance of a comparison, not installing it as a tool. A workspace record could preserve what the Page was for and point to its entry point, saved inputs, and result revisions. A saved report may reopen without the agent; a live preview still needs its server. If a machine or worktree is gone, keep enough context to identify the work and explain what cannot open. Do not substitute a different checkout or start a process on reopen.

Open question: which material does the workspace own, and which does it only reference? Start with references to files the agent saved on purpose. Try a snapshot only if a real workflow needs to keep a result after its worktree goes away. Do not save the whole WebView, credentials, or message channel to make a Page look resumable. Workspace scope is where the item is found, not a grant of file or machine access.

### 5. Ownership of agents, processes, and surfaces

For a comparison assembled by one agent from two helpers' builds, who can update the Page, stop a build, or withdraw the question? Don't infer all three from which pane is next to which.

### 6. Promotion into a workspace tool

What should a person keep when a scratch comparison proves useful again: the source, the entry point, or a way to run it against new inputs? Promotion should not inherit the original agent's authority or decision channel.

### 7. Human-only interactions

What can the agent know about a sign-in or a private review without being able to inspect its contents, act in its place, or replay the interaction? Decide what the agent learns on completion as well as during the interaction.

### 8. Discovery and recovery

Where does someone look for work left by an agent that has since exited? Can they recover the question or result without the original pane, and tell what is still actionable? Start by testing whether the existing agent and work surfaces can answer that without a second inbox.

## Decisions to make before an epic

- Which existing identities survive a process restart, a pane move, a helper on another machine, and an app relaunch? Which should *not* survive?
- What is the smallest trustworthy version check for artifacts people actually review? What do we refuse to attach in v1?
- Where is the originating workspace record stored and removed? What can a connected client see when that origin is offline?
- Which existing agent/work surface can show a request without a second inbox or conflating requests with run failures?
- Can the second agent find the right result from explicit references, or does it need the primary agent to curate a narrower task scope? Do not default to sharing a transcript.
