let floatIndex = 0;
const changes = [
  [
    "StatusPage.tsx",
    "@@ -18,5 +18,6 @@",
    "  <main>",
    "    <StatusHeader />",
    "-   <LatencyTable />",
    "+   <UptimeChart />",
    "+   <IncidentList />",
    "    <StatusFooter />",
    "  </main>",
  ],
  [
    "alerts.ts",
    "@@ -42,4 +42,5 @@",
    "  function notify(check) {",
    "-   if (!check.ok) {",
    "+   if (check.misses >= 3) {",
    "+     recordIncident(check)",
    "      pageTeam(check)",
    "    }",
    "  }",
  ],
  [
    "alerts.test.ts",
    "@@ -0,0 +1,6 @@",
    "+ test('brief outage', () => {",
    "+   missCheck()",
    "+   missCheck()",
    "+   recover()",
    "+   expect(alerts).toHaveLength(0)",
    "+ })",
  ],
];
function viewChange(i) {
  const [file, header, ...lines] = changes[i];
  all(".files button").forEach((b, j) => b.setAttribute("aria-pressed", i === j));
  $(".diffpath").textContent = (i === 2 ? "tests/" : "src/") + file;
  $(".hunk").textContent = header;
  $(".patch").replaceChildren(
    ...lines.map((line) => {
      const el = document.createElement("div");
      el.className = line.startsWith("+") ? "addition" : line.startsWith("-") ? "deletion" : "";
      el.textContent = line;
      return el;
    }),
  );
}
function showFloat(i) {
  const old = $(".floatCanvas .toolCard"),
    from = old?.getBoundingClientRect();
  const prior = floatIndex,
    oldPane = $(".floatCanvas .backdrop")?.getBoundingClientRect();
  const animate = $(".floatCanvas") && !matchMedia("(prefers-reduced-motion: reduce)").matches;
  const chosen = all(".files button").findIndex((b) => b.getAttribute("aria-pressed") === "true");
  if (chosen >= 0) lastFile = chosen;
  renderFloat(i);
  if (!animate || prior === i) return;
  const next = $(".floatCanvas .toolCard"),
    pane = $(".floatCanvas .backdrop");
  const anchor = (id) =>
    $('.barButtons [title="' + (id === 0 ? "lazygit" : "Scratch") + '"]').getBoundingClientRect();
  const morph = (el, a, b, enter, delay = 0) => {
    const rect = el.getBoundingClientRect();
    const base = getComputedStyle(el).transform;
    const transform = (r) =>
      (base === "none" ? "" : base + " ") +
      "translate(" +
      (r.left - rect.left + (r.width - rect.width) / 2) +
      "px," +
      (r.top - rect.top + (r.height - rect.height) / 2) +
      "px) scale(" +
      r.width / rect.width +
      "," +
      r.height / rect.height +
      ")";
    const frames = [
      { transform: transform(a), opacity: enter === true ? 0 : 1 },
      { transform: transform(b), opacity: enter === false ? 0 : 1 },
    ];
    const swapping = old && next && prior < 2 && i < 2;
    return el.animate(frames, {
      duration: swapping ? (enter ? 410 : 340) : enter === false ? 205 : 300,
      delay,
      fill: "backwards",
      easing: swapping
        ? "cubic-bezier(.32,0,.2,1)"
        : enter === false
          ? "cubic-bezier(.44,0,.74,.38)"
          : "cubic-bezier(.18,.86,.26,1)",
    });
  };
  if (oldPane && pane && (prior === 2 || i === 2)) {
    const target = pane.getBoundingClientRect();
    pane.animate(
      [
        { width: oldPane.width + "px", height: oldPane.height + "px" },
        { width: target.width + "px", height: target.height + "px" },
      ],
      { duration: 300, easing: "cubic-bezier(.18,.86,.26,1)" },
    );
  }
  if (old && next && prior !== 0 && i !== 0) {
    morph(next, from, next.getBoundingClientRect());
    return;
  }
  if (old) {
    old.inert = true;
    old.setAttribute("aria-hidden", "true");
    Object.assign(old.style, {
      position: "fixed",
      top: from.top + "px",
      left: from.left + "px",
      width: from.width + "px",
      height: from.height + "px",
      transform: "none",
      pointerEvents: "none",
      zIndex: 3,
    });
    $(".floatStage").append(old);
    const out = morph(old, from, anchor(prior), false);
    out.onfinish = () => old.remove();
  }
  if (next)
    morph(next, anchor(i), next.getBoundingClientRect(), true, old ? (prior < 2 && i < 2 ? 25 : 135) : 0);
}
let lastFile = 0;
function renderFloat(i) {
  floatIndex = i;
  const shell =
    '<div class="log"><b>pulse ❯</b> git status --short\n <em>M</em> src/StatusPage.tsx\n <em>M</em> src/alerts.ts\n<b>??</b> tests/alerts.test.ts\n\n<b>pulse ❯</b> ▍</div>';
  const git = `<div class=gitmock><div class=gitcols><div class=gitnav><fieldset><legend>[1] Status</legend>pulse → <b>main</b></fieldset><fieldset class=files><legend>[2] Files</legend><div>▾ src/</div><button onclick="viewChange(0)"> <em>M</em> StatusPage.tsx</button><button onclick="viewChange(1)"> <em>M</em> alerts.ts</button><div>▾ tests/</div><button onclick="viewChange(2)"> <b>?</b> alerts.test.ts</button></fieldset><fieldset><legend>[3] Local branches</legend><b>↳ main</b><br>  feature/uptime</fieldset><fieldset class=history><legend>[4] Commits</legend><span>98c013f</span> Add check worker<br><span>21a780c</span> Log timeouts<br><span>04b97de</span> Fix retry delay</fieldset></div><fieldset class=gitdiff><legend>Unstaged changes</legend>Δ <strong class=diffpath></strong><div class=hunk></div><div class=patch></div></fieldset></div><div class=githelp>Stage: &lt;space&gt; │ Commit: c │ Discard: d │ Keybindings: ?</div></div>`;
  const glyphs = {
    plus: "M12 4v16M4 12h16",
    bottom: "M3 4h18v16H3zM3 14h18",
    right: "M3 4h18v16H3zM15 4v16",
    scratch: "M3 4h18v16H3zM6 8l4 4-4 4m6 0h5",
    git: "M6 8v8M9 5a3 3 0 1 1-6 0 3 3 0 1 1 6 0M9 19a3 3 0 1 1-6 0 3 3 0 1 1 6 0M21 5a3 3 0 1 1-6 0 3 3 0 1 1 6 0M18 8q0 7-12 7",
    dock: "M20 10V4H3v15h7M13 13h8v7h-8zM6 7l5 5M6 11V7h4",
    minus: "M5 12h14",
    close: "M6 6l12 12M18 6 6 18",
    focus: "M4 10V4h6M4 4l6 6m4 4 6 6m0-6v6h-6",
    command: paths.command,
  };
  const control = (key, label, action, active = false) =>
    `<button class="toolkey ${active ? "lit" : ""}" title="${label}" aria-label="${label}" onclick="${action}"><svg class=glyph viewBox="0 0 24 24"><path d="${glyphs[key]}"/></svg></button>`;
  const hide = "showFloat(3)",
    docked = i === 2;
  const scratch = i === 1 || docked;
  const bar = `<div class=demoBar><button class=activeTab onclick="${hide}">${mark(0)} Build the status page <i class="dot busy"></i></button><div class=barButtons>${control("plus", "New Tab", "showFloat(4)")}${control("bottom", "Bottom Drawer", "showFloat(5)", i === 5)}${control("right", "Right Drawer", "showFloat(6)", i === 6)}${control("scratch", "Scratch", i === 1 ? hide : "showFloat(1)", i === 1)}${control("command", "Command Palette", "showFloat(7)", i === 7)}<i class=sep></i>${control("git", "lazygit", i === 0 ? hide : "showFloat(0)", i === 0)}</div></div>`;
  const card = `<div class="toolCard paper ${scratch ? "scratchExample" : "gitExample"}"><div class="tools">${scratch ? "❯_ Scratch" : "⑂ lazygit"}<span>~/Dev/pulse</span><div class=toolControls>${i === 1 ? control("dock", "Dock Tool", "showFloat(2)") : ""}${docked ? "" : control("minus", "Minimize", hide)}${control("close", "Close", hide)}</div></div>${scratch ? shell : git}</div>`;
  const drawer = i === 5 || i === 6;
  const base = conversation(
    0,
    "Add the uptime chart and test the alert rules.",
    "The chart is in place. I’m checking how the alerts handle a brief outage.",
    "pulse",
  );
  const extra =
    drawer || i === 4
      ? `<div class="paper sampleShell"><div class=tools>❯_ zsh <span>~/Dev/pulse</span>${control("close", "Close", hide)}</div><div class=log><b>pulse ❯</b> ▍</div></div>`
      : i === 7
        ? `<div class="panel samplePalette"><div class=search>${icon("search")} Search commands</div><button class=pick onclick="showFloat(1)">Open Scratch</button><button class=pick onclick="showFloat(0)">Open lazygit</button></div>`
        : "";
  content.innerHTML = `${intro("Keep tools close at hand", "Add a command and set its shortcut in <strong>Settings → Tools</strong>.<br>Press <kbd>⌘</kbd><kbd>;</kbd> to open Scratch, the built-in floating shell.")}<div class="pages demoBody floatDemo"><div class="duo floatStage"><div class="floatCanvas ${docked || i === 6 ? "sideBySide" : i === 5 ? "stacked" : ""}">${i === 4 ? "" : '<div class="backdrop">' + base + "</div>"}${i <= 2 ? card : extra}</div>${bar}</div>${tabs(["lazygit", "Scratch", "Dock Tool"], i, "showFloat")}</div>`;
  if (i === 0) viewChange(lastFile);
  if (i === 4) {
    $(".activeTab").insertAdjacentHTML("afterend", '<button class="activeTab">❯_ zsh</button>');
    $(".activeTab").classList.add("inactive");
  }
}
