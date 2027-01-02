# Web pages in panes

`PageKit` is the only target that uses WebKit. The app reaches a page through `PageSurface`. The rules both apps share are in `zenterm-core`'s `pages`.

## What a pane holds

- **A pane holds a terminal or a page,** as `PaneContent`. Code that reads a pane says what a page means there. A page has no program, so it never counts as busy.
- **A page float is for the person.** An agent can't read it, run script in it or capture it. Its sign-in carries to the agent's other pages.
- **Cookies are kept apart by machine and by agent.** `page_store_key` in the core names each store.
- **An agent can use only the pages it opened,** or that its helpers opened (the core's `page_reach_refusal`).

## Loading

- **A file is served over http by ZenTerm Server,** because a file URL has no origin, so its `fetch` and module scripts fail. The header and the saved layout keep the path, never the served address.
- **A server restart gives a folder a new port.** `PageServedHistory` rewrites the addresses in WebKit's history. Load the page at its new address before restoring, or WebKit ends its web process.
- **A page on another machine reaches that machine's localhost through a forward.** `PageSurface.url` maps the local port back, so nothing above sees it. History for such a page is never saved, since it can hold ports.
- **A path in a page on another machine is that machine's.** Never check it on this Mac's disk.
- **Plain http works because of a key in the app's Info.plist.** A `swift run` build has no bundle, so only a packaged app shows that policy.

## Scripts we add

- **Each feature runs in its own content world,** which the page's scripts can't reach. The theme, Markdown, code and table scripts are separate.
- **The theme goes only to a page from a served folder or a Markdown file.** A website or dev server gets none.
- **Back can restore a page that runs no script of ours,** so the theme is applied again on each commit.
- **`window.zen.send` works only on a served folder or a localhost page,** in the main frame. The checks on a message are `page_message_refusal` in the core.

## WebKit traps

- **It gives animation frames only in a window macOS draws.** `PageAnimationHost` puts a hidden page behind the window's content for one `page.eval`.
- **It applies a new size in steps.** `page.resize` waits until the page reports it.
- **It gives no address for the link under the pointer.** The menu runs WebKit's own new-window item and takes the request it makes.
- **Its saved history is tied to its version.** When it can't be read, the page loads its address.
- **Only one way of taking a picture works for each case.** ScreenCaptureKit draws a pane in the active tab. `takeSnapshot` draws a page in a hidden tab, a page with its own size, and a page while the screen is locked. `cacheDisplay` draws a terminal black.

## Saving and closing

- **A page closes only once its parent's terminal is known to have ended.** A terminal missing from a list, a machine that doesn't answer and a `removed` event are not endings. Closing on one of those deletes the page from that machine's layout.
- **An agent's navigation moves the page on every Mac. A person's moves only theirs.**
- **A scroll never writes the layout.** It goes out with the next real change.
- **A page's web view is made when it is first shown or read.** A load asked for earlier waits.
