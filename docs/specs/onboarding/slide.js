const slideTiming = { duration: 280, easing: "cubic-bezier(0.16, 1, 0.3, 1)" };
let activeSlide;
function switchExample(draw, index) {
  const choices = all(".tabbar button");
  const prior = choices.findIndex((b) => b.getAttribute("aria-pressed") === "true");
  if (prior === index) return;
  activeSlide?.();
  if (draw === showFloat) {
    draw(index);
    return;
  }
  const previous = $("#content .duo, #content .stage");
  const reduced = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const wasFocused = choices.includes(document.activeElement);
  const oldIndex = prior < 0 ? floatIndex : prior;
  const label = $(".intro p");
  const previousButton = choices[prior]?.getBoundingClientRect();
  const scrolls = [...previous.querySelectorAll(".scroll,.transcript,.results")].map((el) => [
    el,
    el.scrollTop,
  ]);
  draw(index);
  if (wasFocused) all(".tabbar button")[index]?.focus({ preventScroll: true });
  if (reduced) return;
  const next = $("#content .duo, #content .stage");
  if (draw === find) {
    const shell = next.querySelector(".picker"),
      old = previous.querySelector(".picker");
    const direction = Math.sign(index - prior);
    const past = document.createElement("div");
    past.inert = true;
    past.className = "past";
    past.setAttribute("aria-hidden", "true");
    past.append(...old.children);
    const fresh = shell.querySelector(".results");
    shell.append(past);
    const motion = [];
    const overlays = [past];
    function play(el, frames, duration, delay = 0, easing = sceneCurve) {
      const animation = el.animate(frames, { delay, duration, easing, fill: "both" });
      motion.push(animation);
      return animation;
    }
    const fadeOut = (el, offset = 0) =>
      play(
        el,
        [
          { opacity: 1, transform: "none" },
          { opacity: 0, transform: "translateX(" + -direction * offset + "px)" },
        ],
        195,
        0,
        "ease-in-out",
      );
    const fadeIn = (el, delay = 120, offset = 0) =>
      play(
        el,
        [
          { opacity: 0, transform: "translateX(" + direction * offset + "px)" },
          { opacity: 1, transform: "none" },
        ],
        315,
        delay,
      );
    function glide(host, rect, target, level) {
      const layer = document.createElement("div"),
        base = host.getBoundingClientRect();
      Object.assign(layer.style, {
        position: "absolute",
        pointerEvents: "none",
        zIndex: level,
        top: target.y - base.y - host.clientTop + "px",
        left: target.x - base.x - host.clientLeft + "px",
        width: target.width + "px",
        height: target.height + "px",
        borderRadius: "6px",
        background: "var(--zen-fill-active)",
        transformOrigin: "left center",
      });
      host.append(layer);
      overlays.push(layer);
      play(
        layer,
        [
          {
            transform:
              "translate(" +
              (rect.x - target.x) +
              "px," +
              (rect.y - target.y) +
              "px) scaleX(" +
              rect.width / target.width +
              ")",
          },
          { transform: "none" },
        ],
        410,
      );
    }
    const bar = $(".tabbar"),
      chosen = bar.querySelector("[aria-pressed=true]");
    const oldActive = past.querySelector(".active"),
      current = fresh.querySelector(".active");
    bar.style.position = "relative";
    bar.style.isolation = "isolate";
    shell.style.isolation = "isolate";
    chosen.style.background = "transparent";
    glide(bar, previousButton, chosen.getBoundingClientRect(), "-1");
    if (oldActive && current) {
      oldActive.style.background = current.style.background = "transparent";
      glide(shell, oldActive.getBoundingClientRect(), current.getBoundingClientRect(), "-1");
    }
    const copy = $(".intro p");
    copy.style.position = "relative";
    const ghost = document.createElement("span");
    ghost.innerHTML = label.innerHTML;
    ghost.setAttribute("aria-hidden", "true");
    Object.assign(ghost.style, { position: "absolute", inset: "0", pointerEvents: "none" });
    const live = document.createElement("span");
    live.append(...copy.childNodes);
    copy.append(live, ghost);
    overlays.push(ghost);
    fadeOut(ghost);
    fadeIn(live, 145);
    fadeOut(past.querySelector(".search input"));
    fadeOut(past.querySelector(".results"), 12);
    fadeOut(past.querySelector(".keys"));
    past.querySelector(".search svg").style.visibility = "hidden";
    fadeIn(shell.querySelector(".search input"), 115);
    fadeIn(shell.querySelector(".keys"), 135);
    let last;
    [...fresh.children].forEach((row, i) => {
      last = fadeIn(row, 115 + i * 29, 15);
    });
    function settle() {
      if (activeSlide !== settle) return;
      activeSlide = null;
      overlays.forEach((el) => el.remove());
      motion.forEach((a) => a.cancel());
      chosen.style.background = "";
      if (current) current.style.background = "";
      live.replaceWith(...live.childNodes);
      shell.removeEventListener("pointerdown", settle, true);
      shell.removeEventListener("keydown", settle, true);
    }
    activeSlide = settle;
    shell.addEventListener("pointerdown", settle, true);
    shell.addEventListener("keydown", settle, true);
    last.onfinish = settle;
    return;
  }
  const width = next.getBoundingClientRect().width;
  const distance = (index > oldIndex ? 1 : -1) * (width + 24);
  const host = next.parentElement;
  const frame = document.createElement("div");
  frame.className = "slideFrame";
  frame.style.height = next.offsetHeight + "px";
  host.insertBefore(frame, next);
  frame.append(next, previous);
  previous.inert = true;
  previous.setAttribute("aria-hidden", "true");
  for (const [el, top] of scrolls) el.scrollTop = top;
  const move = (node, from, to) =>
    node.animate([{ transform: `translateX(${from}px)` }, { transform: `translateX(${to}px)` }], slideTiming);
  const incoming = move(next, distance, 0),
    outgoing = move(previous, 0, -distance);
  function finish() {
    if (activeSlide !== finish) return;
    activeSlide = null;
    incoming.cancel();
    outgoing.cancel();
    previous.remove();
  }
  activeSlide = finish;
  incoming.onfinish = finish;
}
