// Shows a page in Safari on an iPhone 17 Pro. A page this one may look inside gets Safari's heights and moves the bar.

// The heights Safari 27 gives a page, with its bar open and shrunk.
const OPEN = 714;
const SHRUNK = 754;
const UNDER_STATUS = 812;
// How far a scroll goes one way before the bar follows it.
const FOLLOWS_AFTER = 8;
// How long a page that is still adding elements gets before its new pinned ones are lifted, in milliseconds.
const SETTLES_AFTER = 150;

const MOVES = 'cubic-bezier(.22, 1.12, .36, 1)';
const isStill = matchMedia('(prefers-reduced-motion: reduce)');

const phone = document.querySelector('.phone');
const frame = document.querySelector('iframe');
const data = await (await fetch('data.json', { cache: 'no-store' })).json();
const start = new URL(data.src, location.href).href;
const pinned = new WeakMap();
let ownStyle;
let shrunk = false;
let loads = 0;

const inside = () => {
  try {
    return frame.contentWindow.document && frame.contentWindow;
  } catch {
    return null;
  }
};

const inPixels = (value) => value.replace(/([\d.]+)([sld]?)vh\b/g, (_, count, unit) => {
  if (unit === 'd') return `calc(${count} * var(--phone-height, ${OPEN}px) / 100)`;
  return `calc(${count} * ${(unit === 's' ? OPEN : SHRUNK) / 100}px)`;
});

const setHeights = (rules) => {
  for (const rule of rules) {
    if (rule.cssRules) setHeights(rule.cssRules);
    if (!rule.style) continue;
    for (const name of [...rule.style]) {
      const value = rule.style.getPropertyValue(name);
      if (/vh\b/.test(value)) rule.style.setProperty(name, inPixels(value), rule.style.getPropertyPriority(name));
    }
  }
};

// A stylesheet from another address refuses to be read, and keeps its own heights.
const readRules = (sheet) => {
  try {
    return sheet.cssRules;
  } catch {
    return [];
  }
};

const setHeightsAsAdded = (page) => new page.MutationObserver((changes) => {
  for (const node of changes.flatMap((change) => [...change.addedNodes])) {
    if (node.matches?.('style')) setHeights(readRules(node.sheet));
    if (node.matches?.('link[rel=stylesheet]')) node.addEventListener('load', () => setHeights(readRules(node.sheet)));
  }
}).observe(page.document.head, { childList: true });

const isClear = (color) => /^(transparent|rgba\(.*, 0\))$/.test(color);

// Safari keeps what a page pins to the bottom above its bar, and runs a full-width one's color down behind it.
// Animations move them, because React reports an attribute that something else changed.
const liftPinned = (page, duration, isNewOnly = false) => {
  const translate = `0 ${(shrunk ? SHRUNK : OPEN) - UNDER_STATUS}px`;
  for (const element of page.document.body.querySelectorAll('*')) {
    if (pinned.has(element)) {
      if (isNewOnly) continue;
    } else {
      const style = page.getComputedStyle(element);
      if (style.position !== 'fixed') continue;
      const box = element.getBoundingClientRect();
      if (!box.height || box.top <= 0 || box.bottom < OPEN) continue;
      const runsDown = box.width >= frame.clientWidth && !isClear(style.backgroundColor);
      pinned.set(element, runsDown ? { boxShadow: `0 ${UNDER_STATUS - OPEN}px 0 0 ${style.backgroundColor}` } : {});
    }
    element.animate({ translate, ...pinned.get(element) }, { duration, easing: MOVES, fill: 'forwards' });
  }
};

const liftPinnedAsAdded = (page) => {
  let waiting;
  new page.MutationObserver(() => {
    clearTimeout(waiting);
    waiting = setTimeout(() => liftPinned(page, 0, true), SETTLES_AFTER);
  }).observe(page.document.body, { childList: true, subtree: true });
};

const showBar = (small) => {
  shrunk = small;
  phone.classList.toggle('shrunk', small);
  const page = inside();
  if (!page) return;
  const height = small ? SHRUNK : OPEN;
  Object.defineProperty(page, 'innerHeight', { configurable: true, value: height });
  ownStyle.textContent = `:root { --phone-height: ${height}px; scrollbar-width: none }
    ::-webkit-scrollbar { display: none }`;
  liftPinned(page, isStill.matches ? 0 : 420);
  page.dispatchEvent(new page.Event('resize'));
};

const followScroll = (page) => {
  let turnedAt = page.scrollY;
  let isDown = false;
  page.addEventListener('scroll', () => {
    const moved = page.scrollY - turnedAt;
    if ((moved > 0) === isDown || page.scrollY <= 0) turnedAt = page.scrollY;
    if (page.scrollY <= 0) isDown = false;
    else if (Math.abs(moved) > FOLLOWS_AFTER) {
      isDown = moved > 0;
      turnedAt = page.scrollY;
    }
    if (isDown !== shrunk) showBar(isDown);
  });
};

const isDark = (color) => {
  const canvas = Object.assign(document.createElement('canvas'), { width: 1, height: 1 }).getContext('2d');
  canvas.fillStyle = color;
  canvas.fillRect(0, 0, 1, 1);
  const [red, green, blue] = canvas.getImageData(0, 0, 1, 1).data;
  return red * 0.299 + green * 0.587 + blue * 0.114 < 140;
};

const colorPhone = (page) => {
  const painted = page && [page.document.body, page.document.documentElement]
    .map((element) => page.getComputedStyle(element).backgroundColor)
    .find((color) => !isClear(color));
  const color = painted || data.background || '#fff';
  phone.style.setProperty('--page', color);
  phone.classList.toggle('dark', isDark(color));
};

frame.addEventListener('load', () => {
  loads += 1;
  const page = inside();
  phone.classList.toggle('apart', !page);
  colorPhone(page);
  if (page) {
    ownStyle = page.document.createElement('style');
    page.document.head.append(ownStyle);
    Object.defineProperty(page.document.documentElement, 'clientHeight', { configurable: true, value: OPEN });
    for (const sheet of page.document.styleSheets) setHeights(readRules(sheet));
    setHeightsAsAdded(page);
    liftPinnedAsAdded(page);
    followScroll(page);
  }
  showBar(false);
});

const actions = {
  back() {
    const page = inside();
    if (page ? page.location.href === start : loads < 2) return;
    history.back();
  },
  start() {
    if (shrunk) showBar(false);
    else frame.src = start;
  },
  reload() {
    const page = inside();
    if (page) page.location.reload();
    else frame.src = start;
  },
};
for (const button of document.querySelectorAll('[data-do]')) {
  button.addEventListener('click', actions[button.dataset.do]);
}

document.title = data.title;
document.querySelector('.domain').textContent = data.address;
colorPhone(null);
frame.src = start;
