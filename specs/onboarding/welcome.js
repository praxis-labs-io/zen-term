const $ = (s) => document.querySelector(s),
  all = (s) => [...document.querySelectorAll(s)],
  content = $("#content"),
  enabled = new Set();
let step = 0,
  page = 0,
  tool = 0,
  machine = 0,
  design = -1;
const paths = {
  folder: "M3 6q0-2 2-2h5l2 3h7q2 0 2 2v9q0 2-2 2H5q-2 0-2-2z",
  laptop: "M4 16V5h16v11M2 18h20l-2 2H4z",
  server: "M3 3h18v7H3zM3 14h18v7H3zM6 6.5h2M6 17.5h2",
  search: "M17 10a7 7 0 1 1-14 0 7 7 0 1 1 14 0m-2 5 6 6",
  page: "M3 4h18v16H3zM3 9h18M6 6.5h1",
  pulse: "M1 12h6l3-9 4 18 3-9h6",
  bell: "M4 17h16l-2-4V9a6 6 0 0 0-12 0v4zM10 20q2 3 4 0",
  clock: "M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M12 6v6l4 2",
  command: "M9 9H6a3 3 0 1 1 3-3v12a3 3 0 1 1-3-3h12a3 3 0 1 1-3 3V6a3 3 0 1 1 3 3z",
};
const icon = (n) =>
    `<svg class="glyph ${n}" viewBox="0 0 24 24" aria-hidden=true><path d="${paths[n]}"/></svg>`,
  names = ["Claude Code", "Pi", "Antigravity"],
  mark = (i) =>
    `<img class="mark ${i === 0 ? "claude" : ""}" alt="" src="${["claude", "pi-agent", "antigravity"][i]}.svg">`,
  intro = (title, body) => `<div class=intro><h1>${title}</h1><p>${body}</p></div>`,
  tabs = (labels, current, fn) =>
    `<div class=tabbar>${labels.map((v, i) => `<button aria-pressed="${current === i}" onclick="switchExample(${fn},${i})">${v}</button>`).join("")}</div>`,
  agent = (id, title, project, state) =>
    `<div class="agent ${project ? "" : "child"}">${mark(id)}<span>${title}</span><i class="dot ${state}"></i>${project ? `<small>${project}</small>` : ""}</div>`;
const conversations = [
  [
    0,
    "Build the status page",
    "Pulse",
    "busy",
    "Build a status page for our API. Ask Pi to check the alerts.",
    "I’m connecting the uptime chart to the API. Pi is testing what happens when a service goes down.",
    "Editing StatusPage.tsx",
  ],
  [
    1,
    "Test outage alerts",
    "",
    "busy",
    "Check that a brief outage doesn’t wake the on-call team.",
    "The first two missed checks stayed quiet. I’m testing whether the third sends a single alert.",
    "Running alerts.test.ts",
  ],
  [
    1,
    "Write the API spec",
    "Pulse API",
    "",
    "Document how the status page should fetch incidents.",
    "The spec is ready. It includes the response format, a sample incident and the retry rules.",
    "Saved docs/incidents.md",
  ],
  [
    0,
    "Deploy to staging",
    "Infrastructure",
    "blocked",
    "Deploy the new status page to staging.",
    "The checks passed. Deploying will replace the build the team is testing. Should I go ahead?",
    "Waiting for your approval",
  ],
];
let selectedAgent = 0,
  noticeReplay,
  firstAgentSwitch;
function dismissExample() {
  clearTimeout(firstAgentSwitch);
  attentionExample(true);
  const scene = $(".agentScene");
  noticeReplay = setTimeout(() => {
    if (scene.isConnected && selectedAgent !== 3) attentionExample(false);
  }, 4200);
}
function attentionExample(blocked, initial) {
  clearTimeout(noticeReplay);
  const notice = $(".agentNotice");
  if (blocked) {
    if (!notice) return;
    notice.classList.remove("agentNotice");
    notice.inert = true;
    if (motionPreference.matches) {
      notice.remove();
      return;
    }
    notice.getAnimations().forEach((a) => a.cancel());
    notice.animate(
      [
        { opacity: 1, transform: "none" },
        { opacity: 0, transform: "translateX(20px)" },
      ],
      { duration: 170, easing: "ease-in", fill: "forwards" },
    ).onfinish = () => notice.remove();
    return;
  }
  if (notice) return;
  const toast = document.createElement("aside");
  toast.className = "demoNotice agentNotice";
  toast.setAttribute("role", "status");
  toast.innerHTML = `<div class=flex>${icon("bell")}<strong>Deploy to staging</strong><span>Needs You</span></div><p>Claude Code needs approval to replace the staging build.</p><div class=noticeActions><button onclick="dismissExample()">Dismiss</button><button onclick="focusExample(3)">Switch</button></div>`;
  $(".agentScene").append(toast);
  if (!motionPreference.matches)
    toast.animate(
      [
        { opacity: 0, transform: "translateX(35px) scale(.97)" },
        { opacity: 1, transform: "none" },
      ],
      { duration: 410, delay: initial ? 880 : 230, easing: sceneCurve, fill: "backwards" },
    );
}
function conversation(id, prompt, answer, repo, status = "Example", extra = "") {
  return `<div class=tools>${mark(id)} ${names[id]}<span>${status}</span></div><div class=transcript><div class=userline>${prompt}</div><div class=response>${answer}</div>${extra}<div class=ready></div><div class=contextline>${repo} · main</div></div>`;
}
const parentOf = (i) => (i === 1 ? 0 : i);
const parents = [0, 2, 3];
function agentTranscript(i) {
  const [id, title, folder, state, prompt, response, context] = conversations[i];
  const status = `<i class="dot ${state}"></i>${state === "blocked" ? "Needs You" : state ? "Working" : "Done"}`;
  return conversation(
    id,
    prompt,
    response,
    (folder || "Pulse").toLowerCase().replace(" ", "-"),
    status,
    `<div class=workline>${context}</div>`,
  );
}
function focusExample(i) {
  clearTimeout(firstAgentSwitch);
  const clip = $(".agentClip"),
    prior = parentOf(selectedAgent),
    parent = parentOf(i);
  if (i === selectedAgent && clip.firstElementChild) {
    attentionExample(i === 3);
    return;
  }
  settleWorkspace?.();
  selectedAgent = i;
  attentionExample(i === 3, !clip.firstElementChild);
  all(".agentList button").forEach((b, j) => b.setAttribute("aria-pressed", i === j));
  all(".agentTabs button").forEach((b, j) => b.setAttribute("aria-pressed", parents[j] === parent));
  const changed = prior !== parent && clip.firstElementChild;
  const pane = `<div class="paper thread">${agentTranscript(parent)}</div>`;
  if (!clip.firstElementChild) clip.innerHTML = pane;
  const float = $(".agentFloat");
  if (float) {
    if (changed || motionPreference.matches) float.remove();
    else {
      float.inert = true;
      float.classList.remove("agentFloat");
      float.animate(
        [
          { opacity: 1, transform: "none" },
          { opacity: 0, transform: "translateY(12px) scale(.9)" },
        ],
        { duration: 180, easing: "ease-in", fill: "forwards" },
      ).onfinish = () => float.remove();
    }
  }
  if (changed) slidePane(clip, pane, false, parent - prior);
  clip.classList.toggle("helping", i !== parent);
  if (i !== parent) {
    const helper = document.createElement("div");
    helper.className = "paper thread helperCard agentFloat";
    helper.innerHTML = agentTranscript(i);
    helper
      .querySelector(".tools")
      .insertAdjacentHTML(
        "beforeend",
        '<button class="dismissHelper" aria-label="Return to parent agent" title="Minimize" onclick="focusExample(0)">−</button>',
      );
    clip.append(helper);
    if (!motionPreference.matches)
      helper.animate(
        [
          { opacity: 0, transform: "translateY(24px) scale(.82)" },
          { opacity: 1, transform: "none" },
        ],
        { delay: changed ? 205 : 0, duration: 410, easing: sceneCurve, fill: "backwards" },
      );
  }
}
function welcome() {
  selectedAgent = 0;
  content.innerHTML = `${intro("Follow your agents", "Switch between agents in tabs. Select a helper to see its work in a float.")}<div class="pages demoBody"><div class="duo agentScene"><div class="paper agentList"><div class=tools>Agents<span>Example</span></div><div class=roster>${conversations
    .map(([id, title, project, state], i) =>
      agent(id, title, project, state)
        .replace('<div class="agent', '<button onclick="focusExample(' + i + ')" class="agent')
        .replace("</div>", "</button>"),
    )
    .join(
      "",
    )}</div></div><div class=agentDeck><div class=agentClip aria-live=polite></div><div class="workspaceTabs agentTabs" aria-label="Agent tabs">${parents.map((j) => `<button onclick="focusExample(${j})">${mark(conversations[j][0])}${["Status page", "", "API spec", "Deploy"][j]}<i class="dot ${conversations[j][3]}"></i></button>`).join("")}</div></div></div></div>`;
  focusExample(selectedAgent);
  if (!motionPreference.matches)
    firstAgentSwitch = setTimeout(() => {
      if (step === 3 && selectedAgent === 0 && !motionPreference.matches) focusExample(3);
    }, 3800);
}
function setup() {
  content.innerHTML = `${intro("Connect your agents", "Choose which agents can use ZenTerm to open pages, run commands and start helpers.")}<div class=setup>${names.map((name, i) => `<label class=option>${mark(i)}${name}${i === 2 ? "<small>Beta</small>" : ""}<input type=checkbox ${enabled.has(i) ? "checked" : ""} onchange="toggleAgent(this,${i})"></label>`).join("")}<p>ZenTerm adds instructions to the agents you select. You can remove them in Settings. This won’t install an agent.</p></div>`;
}
function toggleAgent(box, i) {
  if (box.checked) enabled.add(i);
  else enabled.delete(i);
  footer();
}
const demos = [
  [
    "Spec",
    "Turn our uptime alerts plan into a spec. Diagram when we should send an alert.",
    "alert-spec.html",
    "I mapped the alert rules and added three failure scenarios. Open one to see what happens.",
    "pulse",
  ],
  [
    "Tracker",
    "Show me the web panes rollout. Which tasks need my attention?",
    "tracker.html",
    "I opened the wave tracker. Filter by Needs You to see what’s waiting for your input.",
    "zen-term",
  ],
  [
    "Design",
    "Show me two designs for our status page and let me pick one.",
    "status-designs.html",
    "One leads with response time, the other with uptime. Pick a direction and we can refine it.",
    "pulse",
  ],
  [
    "Markdown",
    "Open the ZenTerm 2.1 release notes from the repo.",
    "v2.1.0.md",
    "Here’s docs/release-notes/v2.1.0.md. The Pages section covers opening sites and files beside your terminal.",
    "zen-term",
  ],
];
function spec() {
  return `<div class=doc><div class=between><div class=eyebrow>Pulse / Engineering spec</div><div class=tag>Ready for review</div></div><h2>When should we page the team?</h2><p>Ignore a single missed check. Alert once when an outage persists.</p><div class=diagram>${[
    ["pulse", "Monitor", "Every 30 seconds"],
    ["clock", "Confirm", "3 misses in a row"],
    ["bell", "Notify", "1 alert per outage"],
  ]
    .map(
      ([symbol, title, caption]) => `<div class=box>${icon(symbol)}${title}<small>${caption}</small></div>`,
    )
    .join(
      "<div class=arrow></div>",
    )}</div><h3>Failure scenarios</h3><details open><summary><span>Stay quiet</span>A check recovers before the third miss</summary><p>Reset the counter. Keep the public status green and don’t wake the on-call engineer.</p></details><details><summary><span>Notify once</span>Checks keep failing after the alert</summary><p>Attach each failed check to the open incident. Suppress duplicate notifications until the service recovers.</p></details><details><summary><span>Resolve</span>The service comes back online</summary><p>Close the incident, restore the green status and send a recovery notice to the same channel.</p></details></div>`;
}

function art() {
  const line =
    "M0 46 Q12 40 23 44 T44 39 L55 36 61 40 68 33 76 36 85 14 90 28 103 26 110 33 126 35 137 30 148 39 162 37 173 43 189 34 198 37 209 29 217 30 228 10 233 22 241 19 251 27 264 25 280 32 296 28";
  return `<div class=doc><div class=designhead><div class=eyebrow>Pulse / Design review</div><h2>Public status page</h2><p>Should visitors see performance or incident history first?</p></div><div class=pair><div class=concept><div class=tile><div class=between><div class=flex>${icon("pulse")}<b>Pulse</b></div><div class=tag>Operational</div></div><div><strong>128 <small>ms</small></strong><br><small>Median response time</small></div><svg class=chart viewBox="0 0 296 62" preserveAspectRatio=none><defs><linearGradient id=fill x2=0 y2=1><stop stop-color="var(--g)" stop-opacity=".42"/><stop offset="1" stop-color="var(--g)" stop-opacity="0"/></linearGradient></defs><path d="M0 20H296M0 40H296M0 60H296" stroke="var(--l)" stroke-dasharray="3 4"/><path d="${line}V62H0Z" fill="url(#fill)"/><path d="${line}" fill=none stroke="var(--g)" stroke-width=2 stroke-linejoin=round/><circle cx=296 cy=28 r=3 fill="var(--g)"/></svg><div class=between><small>24 hours ago</small><small>Now</small></div></div><button onclick="pick(0)">A · Response Time</button></div><div class=concept><div class="tile lilac"><div class=between><div class=flex>${icon("pulse")}<b>Pulse</b></div><div class=tag>Operational</div></div><div><strong>99.98<small>%</small></strong><br><small>Uptime this week</small></div><div class=bars>${Array.from({ length: 120 }, (_, i) => `<i style="opacity:${i === 43 ? 1 : 0.28 + ((i * 73) % 17) / 24};${i === 43 ? "background:var(--y)" : ""}"></i>`).join("")}</div><div class=between><small>7 days ago</small><small>Today</small></div></div><button onclick="pick(1)">B · Uptime History</button></div></div><div id=reply></div></div>`;
}
function pick(i) {
  design = i;
  all(".concept button").forEach((el, j) => el.setAttribute("aria-pressed", i === j));
  $("#reply").textContent =
    ["“Use A. Add a marker for each outage.”", "“Use B. Let me open an incident from the chart.”"][i] ||
    "Choose a design to see an example reply.";
}
async function pages(i) {
  page = i;
  const [name, prompt, path, answer, repo] = demos[i];
  content.innerHTML = `<div class=pages>${intro("Ask your agent for a page", "Ask for anything from a diagram to a working prototype. Your agent can build it or open a file beside your conversation.")}<div class=demoBody><div class=duo><div class="conversation paper">${conversation(0, prompt, answer, repo)}</div><div class=paper><div class=tools>${icon("page")}${path}</div><div class=scroll>${i === 0 ? spec() : i === 2 ? art() : ""}</div></div></div>${tabs(
    demos.map((x) => x[0]),
    i,
    "pages",
  )}</div></div>`;
  const pane = $(".scroll");
  if (i === 2) pick(design);
  if (i === 1 || i === 3) {
    try {
      const res = await fetch(i === 1 ? "waves.json" : path);
      if (!res.ok) throw Error();
      const raw = await res.text();
      if (!pane.isConnected) return;
      if (i === 1) {
        pane.innerHTML = "<div class=zv data-zen-shell=tracker></div>";
        pane.firstChild.innerHTML = window.waveTracker(JSON.parse(raw));
      } else {
        pane.innerHTML =
          "<div class=md>" +
          window.markdownit({ linkify: false }).render(raw.replace(/<!--[\s\S]*?-->/g, "")) +
          "</div>";
      }
    } catch {
      pane.textContent = "Could not open " + path;
    }
  }
}
const folders = [
  ["Pulse", "main"],
  ["Docs", "main"],
  ["Pulse API", "alerts"],
  ["Infrastructure", "main"],
];
const workspaceTabs = [0, 0, 0, 0];
const tabNames = [
  ["Status page", "Tests", "zsh"],
  ["Alert guide", "Preview"],
  ["API tests", "Server logs", "zsh"],
  ["Services", "Deploy"],
];
let settleWorkspace,
  workspaceTimer,
  tourPhase = 0;
const motionPreference = matchMedia("(prefers-reduced-motion: reduce)");
function scheduleTour(delay = 4200) {
  clearTimeout(workspaceTimer);
  const demo = $(".workspaceDemo");
  if (
    step !== 0 ||
    !demo ||
    document.hidden ||
    motionPreference.matches ||
    demo.matches(":hover") ||
    demo.querySelector(":focus-visible")
  )
    return;
  workspaceTimer = setTimeout(
    () => {
      if (
        !demo.isConnected ||
        demo.matches(":hover") ||
        document.hidden ||
        demo.querySelector(":focus-visible")
      )
        return;
      if (tourPhase === 0) machines(machine, workspaceTabs[machine] === 0 ? 1 : 0, true);
      else if (tourPhase === 1) machines(machine < 2 ? 2 : 0, undefined, true);
      tourPhase = 1 - tourPhase;
      scheduleTour();
    },
    typeof delay === "number" ? delay : 4200,
  );
}
function assembleWorkspace(start = 240, first = true) {
  if (motionPreference.matches) return;
  const demo = $(".workspaceDemo");
  const pieces = [];
  if (first)
    for (const el of [$(".intro"), $("body>footer")])
      pieces.push(
        el.animate([{ opacity: 0 }, { opacity: 1 }], {
          id: "assembly",
          duration: 300,
          delay: start,
          fill: "backwards",
        }),
      );
  function reveal(el, x, y, delay, duration) {
    pieces.push(
      el.animate(
        [
          { opacity: 0, transform: `translate3d(${x}px,${y}px,0) scale(.94)` },
          { opacity: 1, transform: "translate3d(0,0,0) scale(1)" },
        ],
        { id: "assembly", duration, delay: start + delay, easing: sceneCurve, fill: "backwards" },
      ),
    );
  }
  reveal(demo.querySelector(".workspaceNav"), -125, 0, 0, 730);
  demo
    .querySelectorAll(".workArea>.paper")
    .forEach((el, i) => reveal(el, 72, i ? 100 : -100, 145 + i * 145, 770));
  demo.querySelectorAll(".workspaceTabs button").forEach((el, i) => reveal(el, 48, 22, 610 + i * 80, 480));
  const finish = () => {
    for (const a of pieces) if (a.playState === "running") a.finish();
  };
  demo.addEventListener("pointerdown", finish, { once: true, capture: true });
  demo.addEventListener("keydown", finish, { once: true, capture: true });
}
function watchTour(opening) {
  const demo = $(".workspaceDemo");
  demo.addEventListener("pointerenter", () => clearTimeout(workspaceTimer));
  demo.addEventListener("pointerleave", scheduleTour);
  demo.addEventListener("focusin", scheduleTour);
  demo.addEventListener("focusout", () => queueMicrotask(scheduleTour));
  scheduleTour(opening && !motionPreference.matches ? 2240 : 1200);
}
document.addEventListener("visibilitychange", scheduleTour);
motionPreference.addEventListener("change", scheduleTour);
function machines(i, tab = workspaceTabs[i], auto = false) {
  if (!auto) tourPhase = 0;
  settleWorkspace?.();
  const old = machine,
    priorTab = workspaceTabs[old],
    vertical = i !== old;
  const previous = $(".workspaceDemo");
  if (previous && !vertical && tab === priorTab) return;
  machine = i;
  workspaceTabs[i] = tab;
  const folderButton = (n) =>
    `<button class=pick aria-pressed="${i === n}" onclick="machines(${n})">${icon("folder")}${folders[n][0]}<small>${folders[n][1]}</small></button>`;
  const host = i < 2 ? "This Mac" : "build-box",
    local = i < 2;
  const terminal = (title, body) =>
    `<div class=paper><div class=tools>${icon(local ? "laptop" : "server")}${title}<span>${host}</span></div><div class=log>${body}</div></div>`;
  const talk = (id, ask, answer, path) =>
    `<div class=paper>${conversation(id, ask, answer, path, host)}</div>`;
  const views = [
    talk(0, "Start the status page.", "Preview ready at localhost:5173.", "~/Dev/pulse") +
      terminal("Dev server", "<b>❯</b> npm run dev\n<b>Ready</b>  http://localhost:5173"),
    talk(1, "Document how we send outage alerts.", "Saved the guide to docs/alerts.md.", "~/Dev/docs"),
    talk(1, "Run the API tests.", "Running on build-box.", "~/src/pulse-api") +
      terminal(
        "Integration tests",
        "<b>❯</b> npm test\n<b>✓</b> Ignore a single timeout\n<b>✓</b> Notify on the third failure\n<em>◌</em> Check recovery after an outage",
      ),
    terminal(
      "Infrastructure",
      "<span>~/src/infrastructure · main</span>\n<b>❯</b> hostname\nbuild-box\n\n<b>❯</b> docker compose ps --services\napi\nworker\npostgres\n\n<b>❯</b> ▍",
    ),
  ];
  const extras = [
    [
      terminal(
        "Unit tests",
        "<span>~/Dev/pulse · main</span>\n<b>❯</b> npm test\n\n<b>✓</b> Status chart renders the last 24 hours\n<b>✓</b> Incident list shows the latest outage\n<b>✓</b> Alert badge clears on recovery\n\n<b>18 passed</b> · 3 suites",
      ),
      terminal(
        "zsh",
        "<span>~/Dev/pulse · main</span>\n<b>❯</b> git status --short\n <em>M</em> src/StatusPage.tsx\n <em>M</em> src/alerts.ts\n\n<b>❯</b> ▍",
      ),
    ],
    [
      terminal(
        "Docs preview",
        "<span>~/Dev/docs · main</span>\n<b>❯</b> npm run docs:dev\n\n<b>Ready</b>  http://localhost:4321/alerts\n<span>Watching docs/alerts.md</span>",
      ),
    ],
    [
      terminal(
        "Server logs",
        "<b>❯</b> docker compose logs -f api\n\n<span>09:41:01</span>  GET /status      <b>200</b>\n<span>09:41:05</span>  GET /incidents   <b>200</b>\n<span>09:41:31</span>  GET /status      <b>200</b>",
      ),
      terminal(
        "zsh",
        "<span>~/src/pulse-api · alerts</span>\n<b>❯</b> hostname\nbuild-box\n<b>❯</b> uname -s\nLinux\n\n<b>❯</b> ▍",
      ),
    ],
    [
      talk(
        0,
        "Check staging before we deploy.",
        "All checks passed. Ready to deploy.",
        "~/src/infrastructure",
      ),
    ],
  ];
  const panels = `<div class="workArea ${tab || i % 2 ? "single" : i === 2 ? "remote" : ""}">${tab ? extras[i][tab - 1] : views[i]}</div>`;
  const bar = `<div class=workspaceTabs aria-label="Tabs in ${folders[i][0]}">${tabNames[i].map((label, j) => `<button aria-pressed="${tab === j}" onclick="machines(${i},${j})">${!j && i < 3 ? mark(i ? 1 : 0) : i === 3 && j ? mark(0) : "<span class=terminalBadge>❯_</span>"}${label}</button>`).join("")}</div>`;
  const deck = `<div class=workspaceDeck><div class=paneClip>${panels}</div>${bar}</div>`;
  if (!previous) {
    content.innerHTML = `${intro("Workspaces and machines", "Workspaces keep their tabs and panes, on this Mac or over SSH.")}<div class="pages demoBody"><div class="duo workspaceDemo"><div class="paper workspaceNav"><div class=tools>Workspaces<span>Example</span></div><div class=workspaceList><div class=place>${icon("laptop")}This Mac</div>${folderButton(0)}${folderButton(1)}<div class=place>${icon("server")}build-box<small>Linux · SSH</small></div>${folderButton(2)}${folderButton(3)}</div></div><div class=workspaceClip aria-live=polite>${deck}</div></div></div>`;
    return;
  }
  if (vertical) {
    all(".workspaceList .pick").forEach((el, j) => el.setAttribute("aria-pressed", j === i));
    $(".workspaceTabs").outerHTML = bar;
  } else {
    all(".workspaceTabs button").forEach((el, j) => el.setAttribute("aria-pressed", j === tab));
  }
  slidePane($(".paneClip"), panels, vertical, vertical ? i - old : tab - priorTab);
}
function slidePane(clip, panels, vertical, delta) {
  const out = clip.firstElementChild;
  clip.insertAdjacentHTML("afterbegin", panels);
  const incoming = clip.firstElementChild;
  out.inert = true;
  out.setAttribute("aria-hidden", "true");
  if (matchMedia("(prefers-reduced-motion: reduce)").matches) {
    out.remove();
    return;
  }
  const distance = ((vertical ? clip.clientHeight : clip.clientWidth) + 8) * Math.sign(delta);
  const move = (el, a, b) =>
    el.animate(
      [a, b].map((x) => ({ transform: "translate" + (vertical ? "Y" : "X") + "(" + x + "px)" })),
      slideTiming,
    );
  const first = move(incoming, distance, 0),
    last = move(out, 0, -distance);
  const done = () => {
    if (settleWorkspace !== done) return;
    settleWorkspace = null;
    out.remove();
    first.cancel();
    last.cancel();
  };
  settleWorkspace = done;
  first.onfinish = done;
}
const tools = [
  [
    "Workspaces",
    "Search workspaces",
    "Switch",
    "Jump between workspaces on any machine.",
    "⌘ P",
    [
      ["folder", "Pulse", "Current"],
      ["folder", "Pulse API", "build-box"],
      ["folder", "Infrastructure", "main"],
      ["folder", "Docs", "main"],
    ],
  ],
  [
    "Agents",
    "Search agents",
    "Focus",
    "Go straight to an agent that needs you.",
    "⇧ ⌘ O",
    [
      [0, "Build the status page", "busy", "This Mac"],
      [0, "Deploy to staging", "blocked", "This Mac"],
      [1, "Write the API spec", "", "build-box"],
      [1, "Test outage alerts", "busy", "build-box"],
    ],
  ],
  [
    "Commands",
    "Search commands",
    "Run",
    "Find an action without knowing its shortcut.",
    "⇧ ⌘ P",
    [
      ["command", "Keep Awake", "App"],
      ["command", "Open a Page", "Page"],
      ["command", "Open Agent Picker", "Workspace"],
      ["command", "Open Settings", "App"],
    ],
  ],
];
function find(i) {
  tool = i;
  const [title, placeholder, action, line, chord] = tools[i];
  content.innerHTML = `<div class=stage><div class="picker panel"><div class=search>${icon("search")}<input type=search autocomplete=off aria-label="${placeholder}" placeholder="${placeholder}"></div><div class=results></div><div class=keys><span id=selected></span>${action} <kbd>↵</kbd></div></div></div>${intro(
    "Find your way around",
    `${line} &nbsp; ${chord
      .split(" ")
      .map((x) => `<kbd>${x}</kbd>`)
      .join("")}`,
  )}${tabs(
    tools.map((x) => x[0]),
    i,
    "find",
  )}`;
  let idx = 0;
  const input = $(".search input");
  function filter() {
    const results = tools[i][5].filter((r) =>
      r.slice(1).join(" ").toLowerCase().includes(input.value.toLowerCase()),
    );
    let place = "";
    $(".results").innerHTML =
      results
        .map(([sym, label, meta, group], n) => {
          let heading = group && group !== place ? `<div class=place>${group}</div>` : "";
          place = group;
          return (
            heading +
            `<button class="pick ${n === idx ? "active" : ""}">${i === 1 ? mark(sym) : icon(sym)}${label}<small>${i === 1 ? `<i class="dot ${meta}"></i>` : meta}</small></button>`
          );
        })
        .join("") || "<div class=place>No matches</div>";
    all(".pick").forEach(
      (b, n) =>
        (b.onclick = () => {
          idx = n;
          filter();
          $("#selected").textContent = "Example: " + results[n][1] + " ·";
          input.focus();
        }),
    );
  }
  input.oninput = () => {
    idx = 0;
    $("#selected").textContent = "";
    filter();
    content.prepend($(".intro"));
  };
  input.onkeydown = (e) => {
    const list = all(".pick");
    if (!list.length) return;
    if (e.key === "Enter") list[idx].click();
    if (["ArrowDown", "ArrowUp"].includes(e.key)) {
      e.preventDefault();
      idx = (idx + (e.key === "ArrowDown" ? 1 : -1) + list.length) % list.length;
      filter();
    }
  };
  filter();
}
const screens = [
  () => machines(machine),
  () => showFloat(floatIndex),
  () => find(tool),
  welcome,
  () => pages(page),
  setup,
];
function finish() {
  content.innerHTML =
    '<div class="handoff"><div class="tools">' +
    icon("folder") +
    'Home<span>zsh</span></div><div class="log"><b>~ ❯</b> ▍</div></div>';
}
function footer() {
  $("body>footer").innerHTML =
    step === screens.length
      ? '<button class=replay onclick="render(0)">Replay Welcome</button>'
      : `<button id=skip onclick="render(screens.length)" ${step === screens.length - 1 ? "hidden" : ""}>Skip Setup</button><nav class=flex aria-label="Step ${step + 1} of ${screens.length}">${screens.map((_, n) => `<i class="${step === n ? "current" : ""}"></i>`).join("")}</nav><div class=flex>${step ? '<button onclick="goToStep(step-1)">Back</button>' : ""}<button class=primary onclick="goToStep(step+1)">${step === screens.length - 1 ? (enabled.size ? "Connect and Start Using ZenTerm" : "Start Using ZenTerm") : "Continue"}</button></div>`;
}
function render(n) {
  exiting?.cancel();
  exiting = null;
  clearGreeting?.();
  clearTimeout(noticeReplay);
  clearTimeout(firstAgentSwitch);
  for (const a of document.getAnimations()) if (a.id === "assembly") a.cancel();
  const opening = n === 0 && (step === screens.length || !content.firstElementChild);
  clearTimeout(workspaceTimer);
  settleWorkspace?.();
  activeSlide?.();
  step = n;
  function show() {
    (screens[n] || finish)();
    footer();
    if (n === 0) {
      if (opening) assembleWorkspace();
      watchTour(opening);
    }
  }
  if (!opening) {
    show();
    return;
  }
  content.replaceChildren();
  $("body>footer").replaceChildren();
  machine = 0;
  workspaceTabs.fill(0);
  tourPhase = 0;
  greet(show);
}
render(0);
