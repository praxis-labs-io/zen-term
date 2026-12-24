const sceneCurve = "cubic-bezier(.26,.05,.16,1)";
let exiting;
function goToStep(n) {
  if (exiting || step === n) return;
  if (motionPreference.matches) {
    render(n);
    return;
  }
  const sign = n > step ? 1 : -1;
  clearTimeout(workspaceTimer);
  activeSlide?.();
  settleWorkspace?.();
  for (const a of content.getAnimations({ subtree: true })) if (a.id === "assembly") a.finish();
  const oldDot = $("body>footer .current")?.getBoundingClientRect();
  const hide = content.animate(
    [
      { opacity: 1, transform: "none" },
      { opacity: 0, transform: `translateY(${-sign * 15}px) scale(.982)` },
    ],
    { duration: 205, easing: "cubic-bezier(.45,0,.78,.54)", fill: "forwards", id: "departure" },
  );
  exiting = hide;
  hide.onfinish = () => {
    if (exiting !== hide) return;
    exiting = null;
    hide.cancel();
    render(n);
    const dot = $("body>footer .current");
    if (dot && oldDot)
      dot.animate(
        [{ transform: `translateX(${oldDot.x - dot.getBoundingClientRect().x}px)` }, { transform: "none" }],
        { duration: 380, easing: sceneCurve },
      );
    enterStep(n, sign);
  };
}
function enterStep(n, sign) {
  if (motionPreference.matches) return;
  const animate = (el, frames, delay, duration) =>
    el?.animate(frames, { delay, duration, fill: "backwards", easing: sceneCurve, id: "assembly" });
  const reveal = (el, x, y, delay, duration = 560, scale = 0.98) =>
    animate(
      el,
      [
        { opacity: 0, transform: `translate3d(${x}px,${y}px,0) scale(${scale})` },
        { opacity: 1, transform: "none" },
      ],
      delay,
      duration,
    );
  reveal($(".intro"), 0, sign * 15, 0, 440, 1);
  reveal($(".tabbar"), 0, 12, 415, 420, 1);
  switch (n) {
    case 0:
      assembleWorkspace(65, false);
      scheduleTour(2100);
      break;
    case 1: {
      const card = $(".floatCanvas .toolCard");
      const button = $('.barButtons [title="' + (floatIndex === 0 ? "lazygit" : "Scratch") + '"]');
      if (card && button) {
        const box = card.getBoundingClientRect(),
          origin = button.getBoundingClientRect();
        const dx = origin.x + origin.width / 2 - box.x - box.width / 2;
        const dy = origin.y + origin.height / 2 - box.y - box.height / 2;
        const base = getComputedStyle(card).transform;
        const position = base === "none" ? "" : base + " ";
        animate(
          card,
          [
            { opacity: 0, transform: position + `translate(${dx}px,${dy}px) scale(.045)` },
            { opacity: 1, transform: position + "translate(0px,0px) scale(1)" },
          ],
          470,
          660,
        );
        animate(
          button,
          [{ filter: "brightness(1)" }, { filter: "brightness(1.6)" }, { filter: "brightness(1)" }],
          355,
          510,
        );
      }
      reveal($(".floatCanvas .backdrop"), 0, sign * 32, 70, 590, 0.96);
      reveal($(".demoBar"), 0, 15, 170, 410, 1);
      reveal($(".floatCanvas .sampleShell,.floatCanvas .samplePalette"), 0, 16, 250);
      break;
    }
    case 2:
      reveal($(".picker"), 0, 18, 80, 560, 0.93);
      all(".results .pick").forEach((row, i) => reveal(row, 0, 9, 180 + i * 54, 380, 1));
      break;
    case 3:
      reveal($(".agentList"), -58, 0, 75, 580);
      all(".agentList .agent").forEach((row, i) => reveal(row, -14, 0, 145 + i * 50, 390, 1));
      reveal($(".thread"), 35, 0, 210, 570);
      reveal($(".thread .response"), 0, 8, 450, 380, 1);
      break;
    case 4:
      reveal($(".duo .conversation"), -48, 0, 70, 610);
      reveal($(".duo .paper:not(.conversation)"), 64, 0, 225, 650);
      break;
    case 5:
      all(".setup .option").forEach((row, i) => reveal(row, 0, 20, 105 + i * 88, 480, 1));
      reveal($(".setup p"), 0, 9, 370, 460, 1);
      break;
    default:
      reveal($(".handoff"), 0, 12, 0, 430, 1);
  }
}
