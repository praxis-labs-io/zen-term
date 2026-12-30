// Shows a page in Safari on an iPhone 17 Pro. A page this one may look inside gets Safari's heights and moves the bar.

// The heights Safari 27 gives a page, with its bar open and shrunk.
const OPEN = 714;
const SHRUNK = 754;
const UNDER_STATUS = 812;
// How far a scroll goes one way before the bar follows it.
const FOLLOWS_AFTER = 8;
// How often to look for a new page in the frame, and how long one that changes gets before it is read again.
const LOOKS_EVERY = 50;
const SETTLES_AFTER = 150;
const MOVE = { ms: 420, easing: 'cubic-bezier(.22, 1.12, .36, 1)' };
const isStill = matchMedia('(prefers-reduced-motion: reduce)');

const phone = document.querySelector('.phone');
const frame = document.querySelector('iframe');
const data = await (await fetch('data.json', { cache: 'no-store' })).json();
const start = new URL(data.src, location.href).href;
const entries = history.length;
const lifts = new Map();
let shrunk = false;
let seen;
let home;
let ownStyle;
let turnedAt = 0;
let settlesAt = 0;
let waiting;
let stepsAway = 0;
let isOwnLoad = true;

// The page in the frame, or null for one from another address, which a browser lets nothing look inside.
const inside = () => frame.contentDocument && frame.contentWindow;

const inPixels = (css) => css.replace(/(-?[\d.]+)([sld]?)vh\b/g, (_, count, unit) => {
  if (unit === 'd') return `calc(${count} * var(--phone-height, ${OPEN}px) / 100)`;
  return `calc(${count} * ${(unit === 's' ? OPEN : SHRUNK) / 100}px)`;
});

// A stylesheet from another address refuses to be read, and keeps its own heights.
const rulesOf = (sheet) => {
  try {
    return sheet?.cssRules ?? [];
  } catch {
    return [];
  }
};

const setHeights = (rules) => {
  for (const rule of rules) {
    setHeights(rule.styleSheet ? rulesOf(rule.styleSheet) : rule.cssRules ?? []);
    if (!rule.style) continue;
    if (/\dvh|\d[sld]vh/.test(rule.style.cssText)) rule.style.cssText = inPixels(rule.style.cssText);
    if (!/(^|,)\s*(html|:root)\b/.test(rule.selectorText ?? '')) continue;
    for (const name of ['height', 'min-height']) {
      const [, share] = /^([\d.]+)%$/.exec(rule.style.getPropertyValue(name)) ?? [];
      if (share) rule.style.setProperty(name, `${(share * OPEN) / 100}px`, rule.style.getPropertyPriority(name));
    }
  }
};

const isClear = (color) => /^(transparent|rgba\(.*, 0\))$/.test(color);
const hiddenBy = (small) => UNDER_STATUS - (small ? SHRUNK : OPEN);

// Safari runs a full-width element's color down behind the bar.
const runDown = (element, style) => {
  const box = element.getBoundingClientRect();
  const touches = style.position === 'fixed' && box.width >= frame.clientWidth && box.bottom >= UNDER_STATUS;
  if (!touches || isClear(style.backgroundColor)) return {};
  const down = `0 ${hiddenBy(false)}px 0 0 ${style.backgroundColor}`;
  return { boxShadow: style.boxShadow === 'none' ? down : `${style.boxShadow}, ${down}` };
};

// Raises what the page pins to the bottom, which Safari keeps above its bar. Animations do it, because React reports
// an attribute that something else changed.
const lift = (page, from, to, duration) => {
  for (const animation of lifts.values()) animation.cancel();
  lifts.clear();
  const pinned = [...page.document.body.querySelectorAll('*')].flatMap((element) => {
    const style = page.getComputedStyle(element);
    if (style.position !== 'fixed' && style.position !== 'sticky') return [];
    const bottom = String(element.computedStyleMap().get('bottom'));
    return bottom === 'auto' ? [] : [{ element, bottom, shadow: runDown(element, style) }];
  });
  for (const { element, bottom, shadow } of pinned) {
    const frames = [from, to].map((by) => ({ bottom: `calc(${bottom} + ${by}px)`, ...shadow }));
    lifts.set(element, element.animate(frames, { duration, easing: MOVE.easing, fill: 'forwards' }));
  }
};

const showBar = (small) => {
  const from = hiddenBy(shrunk);
  shrunk = small;
  phone.classList.toggle('shrunk', small);
  const page = inside();
  if (!page) return;
  const height = small ? SHRUNK : OPEN;
  const duration = isStill.matches ? 0 : MOVE.ms;
  settlesAt = performance.now() + duration;
  Object.defineProperty(page, 'innerHeight', { configurable: true, value: height });
  ownStyle.textContent = `:root { --phone-height: ${height}px; scrollbar-width: none }
    ::-webkit-scrollbar { display: none }
    html::after { content: ''; display: block; height: ${hiddenBy(false)}px }`;
  lift(page, from, hiddenBy(small), duration);
  page.dispatchEvent(new page.Event('resize'));
};

const followScroll = (page) => {
  const y = page.scrollY;
  if (y <= 0 || (shrunk ? y >= turnedAt : y <= turnedAt)) {
    turnedAt = y;
    if (y <= 0 && shrunk) showBar(false);
  } else if (Math.abs(y - turnedAt) > FOLLOWS_AFTER) {
    turnedAt = y;
    showBar(!shrunk);
  }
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

const read = (page) => {
  setHeights([...page.document.styleSheets, ...page.document.adoptedStyleSheets].flatMap((sheet) => [...rulesOf(sheet)]));
  colorPhone(page);
};

const readSoon = () => {
  waiting ??= setTimeout(() => {
    waiting = undefined;
    const page = inside();
    if (!page || page.document !== seen) return;
    if (performance.now() < settlesAt) return readSoon();
    read(page);
    lift(page, hiddenBy(shrunk), hiddenBy(shrunk), 0);
  }, SETTLES_AFTER);
};

const setUp = (page) => {
  const { document: opened } = page;
  seen = opened;
  home ??= page.location.href;
  turnedAt = page.scrollY;
  phone.classList.remove('apart');
  ownStyle = opened.createElement('style');
  opened.head.append(ownStyle);
  Object.defineProperty(opened.documentElement, 'clientHeight', { configurable: true, value: OPEN });
  read(page);
  showBar(false);
  page.addEventListener('scroll', () => followScroll(page));
  opened.addEventListener('load', readSoon, true);
  new page.MutationObserver(readSoon).observe(opened, {
    attributeFilter: ['class', 'data-theme'], characterData: true, childList: true, subtree: true,
  });
};

const look = () => {
  const page = inside();
  if (!page || page.document === seen || page.location.href === 'about:blank') return;
  if (page.document.readyState !== 'loading') setUp(page);
};
setInterval(look, LOOKS_EVERY);

frame.addEventListener('load', () => {
  if (inside()) {
    look();
    readSoon();
  } else {
    if (!isOwnLoad) stepsAway += 1;
    phone.classList.add('apart');
    colorPhone(null);
    showBar(false);
  }
  isOwnLoad = false;
});

const goHome = () => {
  isOwnLoad = true;
  frame.src = start;
};

const actions = {
  back() {
    const page = inside();
    if (page ? page.location.href === home || history.length === entries : !stepsAway) return;
    if (!page) stepsAway -= 1;
    isOwnLoad = true;
    history.back();
  },
  start() {
    if (shrunk) return showBar(false);
    stepsAway = 0;
    goHome();
  },
  reload() {
    const page = inside();
    if (page) page.location.reload();
    else goHome();
  },
};
for (const button of document.querySelectorAll('[data-do]')) {
  button.addEventListener('click', actions[button.dataset.do]);
}

document.title = data.title;
document.querySelector('.domain').textContent = data.address;
colorPhone(null);
goHome();
