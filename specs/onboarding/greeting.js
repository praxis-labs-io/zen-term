let clearGreeting;
function greet(startWorkspace) {
  const splash = document.createElement("div");
  splash.className = "greeting";
  const ribbon = Array.from({ length: 26 }, (_, i) => {
    const q = i / 25,
      a = Math.sin(q * Math.PI),
      y = 150 + q * 144;
    const d = `M-16 ${y} C105 ${-40 + q * 370} 205 ${425 - q * 230} 346 ${210 - 58 * q} S505 ${202 + q * 12} 600 202`;
    return `<path d="${d}" stroke-width="${i % 8 === 0 ? 1.25 : 0.72}" opacity="${0.18 + 0.36 * a}"/>`;
  }).join("");
  const glints = Array.from(
    { length: 36 },
    (_, i) =>
      `<circle cx="${50 + ((i * 127) % 500)}" cy="${202 + Math.sin(41 * i) * ((i * 87) % 150)}" r="${0.6 + (i % 3) * 0.35}" opacity="${0.18 + 0.08 * (i % 6)}"/>`,
  ).join("");
  splash.innerHTML = `<style>
    .greeting{overflow:hidden;isolation:isolate;cursor:default;user-select:none;--shine:var(--zen-ansi-15);--mint:var(--zen-ansi-2);--sky:var(--zen-accent)}

    .welcomeLockup{font-family:WelcomeInter,-apple-system,sans-serif;text-align:center;width:100%;position:relative;margin-top:-3vh}
    .welcomeArt{position:relative;display:grid;place-items:center;height:clamp(126px,18vw,190px)}
    .halo{position:absolute;width:min(112vw,1150px);aspect-ratio:2;pointer-events:none;background:radial-gradient(ellipse closest-side,color-mix(in srgb,var(--a) 16%,transparent),color-mix(in srgb,var(--a) 6%,transparent) 52%,transparent)}
    .greeting .silk{position:absolute;width:max(100%,800px);height:auto;overflow:visible;pointer-events:none;z-index:-1}
    .greeting .silk path{stroke-dasharray:none}.greeting .silk .sparkline{stroke-dasharray:90 640;stroke-linecap:round}
    .jewel{position:relative;width:clamp(126px,18vw,190px);height:clamp(126px,18vw,190px);isolation:isolate}.jewel img{width:100%;height:100%;display:block}
    .facet{position:absolute;inset:9.9%;overflow:hidden;border-radius:25%;box-shadow:inset 0 0 0 1px color-mix(in srgb,var(--mint) 17%,transparent)}
    .sheen{position:absolute;inset:-60%;background:linear-gradient(116deg,transparent 32%,color-mix(in srgb,var(--mint) 10%,transparent) 42%,color-mix(in srgb,var(--shine) 36%,transparent) 48%,color-mix(in srgb,var(--shine) 58%,transparent) 49%,transparent 52%,color-mix(in srgb,var(--sky) 12%,transparent) 56%,transparent 64%);mix-blend-mode:screen}
    .flare{position:absolute;width:22%;height:22%;right:5%;top:6%;background:var(--shine);clip-path:polygon(50% 0,54% 39%,61% 46%,100% 50%,61% 54%,54% 61%,50% 100%,46% 61%,39% 54%,0 50%,39% 46%,46% 39%);transform-origin:center}
    .greeting .welcomeLockup h1{font-size:clamp(30px,4.25vw,54px);font-weight:600;letter-spacing:-.045em;line-height:1.12;margin:clamp(20px,3.1vh,34px) 12px 9px}
    .welcomeLockup p{font-size:clamp(14px,1.55vw,18px);color:var(--s);letter-spacing:-.015em;margin:0 auto;padding:0 20px;max-width:600px;text-wrap:balance}

    @media(prefers-reduced-motion:reduce){.greeting .flare,.greeting .sheen,.greeting .sparkline{display:none}.greeting .waves{opacity:.65}}
  </style><div class=welcomeLockup><div class=welcomeArt><div class=halo></div>
    <svg class=silk aria-hidden=true viewBox="0 0 1200 404" fill=none><defs><linearGradient id=waveTint><stop stop-color="var(--sky)" stop-opacity=".08"/><stop offset=".5" stop-color="var(--sky)" stop-opacity=".72"/><stop offset="1" stop-color="var(--mint)"/></linearGradient><g id=wave><g stroke="url(#waveTint)">${ribbon}</g><g fill="var(--mint)">${glints}</g></g></defs>
    <g class=waves><use href="#wave"/><use href="#wave" transform="translate(1200 404) scale(-1 -1)"/></g>
    <g stroke="var(--mint)" stroke-width="1.7"><path class=sparkline d="M0 214 C105 145 205 310 346 181 S505 208 600 202"/><path class=sparkline transform="translate(1200 404) scale(-1 -1)" d="M0 214 C105 145 205 310 346 181 S505 208 600 202"/></g></svg>
    <div class=jewel><img src="app-icon.png" alt=""><div class=facet><div class=sheen></div></div><div class=flare></div></div></div>
    <h1>Welcome to ZenTerm</h1><p>One workspace for you and your agents.</p><button class="primary start">Get Started</button></div>`;
  document.body.append(splash);
  const startButton = splash.querySelector(".start");
  let loop;
  const end = () => {
    cancelAnimationFrame(loop);
    splash.remove();
    document.removeEventListener("keydown", key);
    clearGreeting = null;
  };
  let leaving = false;
  function begin() {
    if (leaving) return;
    leaving = true;
    document.removeEventListener("keydown", key);
    if (motionPreference.matches) {
      end();
      startWorkspace();
      return;
    }
    splash.querySelector(".welcomeLockup").animate(
      [
        { opacity: 1, transform: "none" },
        { opacity: 0, transform: "scale(1.045) translateY(-8px)" },
      ],
      { duration: 380, easing: "ease-in-out", fill: "forwards" },
    );
    const fade = splash.animate([{ opacity: 1 }, { opacity: 0 }], {
      delay: 100,
      duration: 380,
      fill: "forwards",
      easing: "ease-in-out",
    });
    fade.onfinish = end;
    startWorkspace();
    const glow = document.createElement("div");
    glow.className = "afterglow";
    content.append(glow);
    const dissolve = glow.animate([{ opacity: 1 }, { opacity: 0 }], {
      duration: 1500,
      delay: 400,
      easing: "ease-out",
      fill: "forwards",
    });
    dissolve.onfinish = () => glow.remove();
  }
  function key(e) {
    if (e.key === "Enter" && !e.repeat) {
      e.preventDefault();
      begin();
    }
  }
  startButton.onclick = begin;
  document.addEventListener("keydown", key);
  clearGreeting = end;
  if (motionPreference.matches) return;
  const curve = "cubic-bezier(.2,.74,.18,1)";
  const run = (el, frames, duration, delay = 0, easing = curve) =>
    el.animate(frames, { duration, delay, easing, fill: "both", id: "welcome" });
  const part = (sel, ...args) => run(splash.querySelector(sel), ...args);
  const forge = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  forge.setAttribute("viewBox", "0 0 512 512");
  forge.setAttribute("aria-hidden", "true");
  forge.style.cssText =
    "position:absolute;width:clamp(126px,18vw,190px);aspect-ratio:1;overflow:visible;pointer-events:none;z-index:2";
  const symbol =
    "M162 360 L189 363 H337 Q370 363 359 338 L260 162 Q255 149 272 149 H344 Q363 149 352 163 L300 217 M258 159 V257 L184 183 Q163 166 163 193 V254 Q163 269 177 281 L258 363 M214 318 H155 Q144 319 153 331 L179 358 Q183 363 191 363 M258 257 L355 354";
  forge.innerHTML =
    '<path d="' +
    symbol +
    '" stroke="var(--mint)" fill="none" stroke-linejoin="round" stroke-linecap="round" stroke-width="14"/>';
  splash.querySelector(".welcomeArt").append(forge);
  const trace = forge.firstChild,
    length = trace.getTotalLength();
  trace.style.strokeDasharray = length;
  trace.style.filter = "drop-shadow(0 0 16px var(--mint))";
  run(
    trace,
    [
      { opacity: 0, strokeDashoffset: String(length) },
      { opacity: 0.95, strokeDashoffset: "0", offset: 0.86 },
      { opacity: 1, strokeDashoffset: "0" },
    ],
    1190,
    620,
    "cubic-bezier(.37,0,.22,1)",
  );
  const unit = 512 / forge.getBoundingClientRect().width;
  for (let i = 0; i < 164; i++) {
    const seed = (k) => 0.5 + 0.5 * Math.sin(i * k + 31.6);
    const dot = document.createElementNS(forge.namespaceURI, "circle");
    const target = trace.getPointAtLength((length * i) / 164);
    dot.setAttribute("cx", target.x);
    dot.setAttribute("cy", target.y);
    dot.setAttribute("r", 2.2 + seed(5.41) * 3.3);
    dot.style.fill = i % 5 ? "var(--mint)" : "var(--shine)";
    forge.append(dot);
    const side = target.x < 256 ? -1 : 1;
    const dx = side * (0.08 + 0.34 * seed(51.29)) * innerWidth * unit;
    const dy = (seed(39.76) - 0.5) * Math.min(440, innerHeight * 0.52) * unit;
    const at = (x, y) => "translate(" + x + "px," + y + "px)";
    run(
      dot,
      [
        { opacity: 0, transform: at(dx, dy) },
        { opacity: 0.28 + seed(4.12) * 0.65, transform: at(dx * 0.75, dy * 0.74 + side * 80), offset: 0.3 },
        { opacity: 1, transform: at(0, 0), offset: 0.93 },
        { opacity: 0.65, transform: at(0, 0) },
      ],
      1020 + 330 * seed(13.17),
      350 * seed(11.3),
      "cubic-bezier(.28,.04,.3,1)",
    );
  }
  run(forge, [{ opacity: 1 }, { opacity: 0 }], 440, 1840, "ease-in-out");
  part(
    ".jewel",
    [
      {
        opacity: 0,
        transform:
          "perspective(850px) translateY(14px) rotateX(20deg) rotateY(-15deg) rotateZ(-3deg) scale(.78)",
        filter: "blur(9px)",
        easing: "cubic-bezier(.22,.62,.25,1)",
      },
      {
        offset: 0.56,
        opacity: 1,
        transform:
          "perspective(850px) translateY(-2px) rotateX(-2deg) rotateY(2deg) rotateZ(0deg) scale(1.024)",
        filter: "blur(0px)",
        easing: "cubic-bezier(.25,.05,.22,1)",
      },
      {
        opacity: 1,
        transform: "perspective(850px) translateY(0) rotateX(0deg) rotateY(0deg) rotateZ(0deg) scale(1)",
        filter: "blur(0px)",
      },
    ],
    1230,
    1580,
    "linear",
  );
  part(
    ".waves",
    [
      { opacity: 0 },
      { opacity: 0.86, offset: 0.04 },
      { opacity: 0.92, offset: 0.38 },
      { opacity: 0.65 },
    ],
    5700,
    0,
    "ease-in-out",
  );
  part(
    ".halo",
    [
      { opacity: 0 },
      { opacity: 1, offset: 0.4 },
      { opacity: 0.7 },
    ],
    3800,
    0,
    "ease-in-out",
  );
  splash.querySelectorAll(".sparkline").forEach((el) =>
    run(
      el,
      [
        { strokeDashoffset: "100", opacity: 0 },
        { strokeDashoffset: "-200", opacity: 0.85, offset: 0.52 },
        { strokeDashoffset: "-630", opacity: 0 },
      ],
      1660,
      230,
      "ease-in",
    ),
  );
  part(
    ".sheen",
    [{ transform: "translateX(-61%)" }, { transform: "translateX(61%)" }],
    1450,
    2220,
    "cubic-bezier(.42,0,.26,1)",
  );
  part(
    ".flare",
    [
      { opacity: 0, transform: "rotate(-24deg) scale(.1)" },
      { opacity: 1, transform: "rotate(0deg) scale(1)", offset: 0.38 },
      { opacity: 0, transform: "rotate(23deg) scale(.06)" },
    ],
    800,
    2580,
    "ease-in-out",
  );
  for (const [selector, delay] of [
    ["h1", 2020],
    ["p", 2370],
  ])
    part(
      selector,
      [
        { opacity: 0, transform: "translateY(13px)" },
        { opacity: 1, transform: "none" },
      ],
      920,
      delay,
    );
  part(
    ".start",
    [
      { opacity: 0, transform: "translateY(8px)" },
      { opacity: 1, transform: "none" },
    ],
    660,
    3100,
  );
  const silk = splash.querySelector(".silk");
  const strands = [...silk.querySelectorAll("#wave path")];
  const dust = [...silk.querySelectorAll("#wave circle")].map((el) => ({
    el,
    x: el.cx.baseVal.value,
    y: el.cy.baseVal.value,
  }));
  const lights = [5, 14, 21].map((index, i) => {
    const el = strands[index].cloneNode();
    el.style.cssText = `stroke:var(--mint);stroke-width:${i === 1 ? 1.8 : 1.2};stroke-dasharray:${[22, 48, 11][i]} 860;stroke-linecap:round;opacity:0`;
    silk.querySelector("#wave").append(el);
    return { el, index };
  });
  let last = 0,
    aim = 0,
    tilt = 0;
  const born = performance.now();
  splash.addEventListener("pointermove", (e) => {
    aim = e.clientY / innerHeight - 0.5;
  });
  splash.addEventListener("pointerleave", () => {
    aim = 0;
  });
  function drift(now) {
    if (!splash.isConnected || motionPreference.matches) return;
    loop = requestAnimationFrame(drift);
    if (now - born > 2400 && now - last < 40) return;
    last = now;
    const age = Math.max(0, (now - born) / 1000);
    const t = (age - 2.6) * 0.43;
    const mix = Math.min(1, (age * 0.43) / 2.3);
    const strength = 0.31 * mix * mix * (3 - 2 * mix);
    tilt += (aim - tilt) * 0.065;
    const sin = Math.sin;
    const sweep = sin(0.86 * t),
      lift = sin(1.27 * t + 0.8),
      fold = sin(0.57 * t + 1.6);
    strands.forEach((el, i) => {
      const q = i / 25,
        k = q - 0.5;
      if (age < 2.4) {
        const travel = Math.max(0, (age - 0.2 - 0.22 * q) / (1.5 + 0.48 * q + 0.07 * sin(i * 2.4)));
        el.style.strokeDasharray = `${800 * travel * (1.42 - 0.42 * travel)} 1200`;
      } else if (el.style.strokeDasharray) el.style.removeProperty("stroke-dasharray");
      const flutter = strength * sin(1.63 * t + 5.1 * q + 0.4 * sin(t * 0.71));
      const y = 150 + q * 144 + strength * (64 * sweep + 78 * k * fold);
      const crest = -40 + q * 370 + strength * (118 * lift - 220 * k * (1 + fold) + 64 * tilt) + 32 * flutter;
      const trough = 425 - q * 230 + strength * (96 * sin(0.94 * t + 2) + 185 * k * (1 + sweep));
      const bend = 210 - 58 * q + strength * (42 * sin(t + q * 2.2) + 36 * k * lift + 42 * tilt) - 17 * flutter;
      const pivot = 346 + strength * (58 * fold + 18 * sin(t + q));
      el.setAttribute(
        "d",
        `M-16 ${y} C105 ${crest} 205 ${trough} ${pivot} ${bend} S505 ${202 + q * 12 + strength * 38 * sin(0.77 * t + q * 3)} 600 202`,
      );
    });
    lights.forEach(({ el, index }, i) => {
      const phase = (1 + t / (4.6 + i * 0.72) + i * 0.31) % 1;
      el.setAttribute("d", strands[index].getAttribute("d"));
      el.style.strokeDashoffset = String(58 - phase * 770);
      el.style.opacity = String(Math.min(1, Math.max(0, age - 2)) * strength * 0.75 * sin(Math.PI * phase) ** 2);
    });
    dust.forEach(({ el, x, y }, i) => {
      el.setAttribute("cx", x + strength * 7 * sin(t * 0.53 + i));
      el.setAttribute("cy", y + strength * (7 * sin(t * 0.8 + i * 2) + 12 * tilt));
      const flicker = 0.5 + 0.5 * sin(t * (1.3 + (i % 5) * 0.4) + i * 5);
      el.style.opacity = String(
        Math.min(1, Math.max(0, (age - 0.12 - x / 430) * 2)) *
          ((0.18 + 0.08 * (i % 6)) * (1 - mix) + mix * (0.11 + 0.13 * flicker + 0.48 * flicker ** 14)),
      );
      el.setAttribute("r", 0.6 + (i % 3) * 0.35 + mix * 0.42 * flicker ** 12);
    });
  }
  loop = requestAnimationFrame(drift);
  splash
    .querySelector(".halo")
    .animate([{ opacity: 0.7 }, { opacity: 1 }], {
      duration: 5600,
      delay: 3800,
      easing: "ease-in-out",
      iterations: Infinity,
      direction: "alternate",
    });
}
