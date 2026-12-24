// Renders a Markdown spec with ZenTerm's own renderer, then adds contents, the states of the work items it names and design embeds.
import { frame, fitFrames } from './designs.js';

const esc = (s) => String(s ?? '').replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
const STATES = {
  queued: ['Queued', 'ink-muted'], ready: ['Ready', 'ink-muted'], waiting: ['Waiting', 'ink-muted'], working: ['In Flight', 'working'], review: ['In Review', 'done'],
  ship: ['Ready to Ship', 'done'], blocked: ['Blocked', 'blocked'], design: ['Needs Design', 'info'], done: ['Done', 'positive'], canceled: ['Canceled', 'ink-faint'],
};

const loadScript = (src) => new Promise((resolve, reject) => {
  const script = document.createElement('script');
  script.src = src;
  script.onload = resolve;
  script.onerror = () => reject(new Error(`${src} did not load`));
  document.head.append(script);
});

const text = async (src) => {
  const response = await fetch(src, { cache: 'no-store' });
  if (!response.ok) throw new Error(`${src} did not load: ${response.status}`);
  return response.text();
};

const render = async (host, source, vendor) => {
  const [renderer, stylesheet] = await Promise.all([text(`${vendor}/markdown.js`), text(`${vendor}/markdown.css`)]);
  if (/^\s*(```|~~~)\s*mermaid/m.test(source)) await loadScript(`${vendor}/mermaid.min.js`);
  globalThis.zenMarkdownSetup = { stylesheet: `@scope (.sp) {\n${stylesheet}\n}` };
  const page = {
    body: { textContent: source, replaceChildren: (article) => host.replaceChildren(article) },
    head: document.head,
    documentElement: document.documentElement,
    createElement: (name) => document.createElement(name),
  };
  new Function('document', renderer)(page);
  return host.querySelector('.markdown');
};

const linkItems = (article, items) => {
  const byId = new Map(items.filter((item) => item.id).map((item) => [item.id, item]));
  if (!byId.size) return;
  const ids = [...byId.keys()].map((id) => id.replace(/[^\w-]/g, '\\$&')).sort((a, b) => b.length - a.length);
  const pattern = new RegExp(`\\b(${ids.join('|')})\\b(?!-?\\d)`, 'g');
  const walker = document.createTreeWalker(article, NodeFilter.SHOW_TEXT, (node) => (node.parentElement.closest('a, pre, code, h1, h2, h3') ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT));
  const nodes = [];
  while (walker.nextNode()) nodes.push(walker.currentNode);
  nodes.forEach((node) => {
    const html = esc(node.data).replace(pattern, (id) => {
      const item = byId.get(id);
      const [word, role] = STATES[item.state] || ['', 'ink-faint'];
      const mark = `class="sp-item" title="${esc([item.title, word].filter(Boolean).join(' · '))}" style="--role: var(--zen-${role})"`;
      return item.url ? `<a ${mark} href="${esc(item.url)}">${id}</a>` : `<span ${mark}>${id}</span>`;
    });
    if (html === esc(node.data)) return;
    const holder = document.createElement('template');
    holder.innerHTML = html;
    node.replaceWith(holder.content);
  });
};

const embedDesigns = (article, designs) => article.querySelectorAll('code.language-design').forEach((code) => {
  const name = code.textContent.trim();
  const board = designs.flatMap((group) => group.boards).find((b) => b.name === name);
  if (!board) { code.textContent = `No design is named "${name}".`; return; }
  const figure = document.createElement('figure');
  figure.className = 'sp-design';
  figure.innerHTML = `<div>${frame(board.views[0], name)}</div><figcaption>${esc(name)}<a href="${esc(board.views[0].src)}">Open Full Size</a></figcaption>`;
  code.parentElement.replaceWith(figure);
});

const addContents = (host, article) => {
  const headings = [...article.querySelectorAll('h2, h3')];
  if (headings.length < 3) return;
  const used = new Set();
  headings.forEach((h) => {
    const base = h.textContent.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '') || 'section';
    let id = `spec-${base}`;
    for (let n = 2; used.has(id); n++) id = `spec-${base}-${n}`;
    used.add(id);
    h.id = id;
  });
  const go = (h) => h.scrollIntoView({ block: 'start' });
  const rail = document.createElement('nav');
  rail.className = 'sp-contents';
  rail.setAttribute('aria-label', 'Contents');
  rail.innerHTML = headings.map((h, i) => `<button data-i="${i}" data-level="${h.tagName}">${esc(h.textContent)}</button>`).join('');
  rail.addEventListener('click', (event) => { const button = event.target.closest('button'); if (button) go(headings[button.dataset.i]); });
  const jump = document.createElement('select');
  jump.className = 'sp-jump';
  jump.setAttribute('aria-label', 'Jump to section');
  headings.forEach((h, i) => jump.add(new Option((h.tagName === 'H3' ? '    ' : '') + h.textContent, i)));
  jump.addEventListener('change', () => go(headings[jump.value]));
  host.prepend(rail, jump);

  const mark = () => {
    if (!host.offsetParent) return;
    const line = parseFloat(getComputedStyle(headings[0]).scrollMarginTop) + 8;
    const atEnd = innerHeight + scrollY >= document.documentElement.scrollHeight - 2 && scrollY > 0;
    const passed = headings.findLastIndex((h) => h.getBoundingClientRect().top <= line);
    const current = atEnd ? headings.length - 1 : Math.max(0, passed);
    rail.querySelectorAll('button').forEach((button, i) => button.toggleAttribute('aria-current', i === current));
    jump.value = current;
  };
  addEventListener('scroll', mark, { passive: true });
  addEventListener('resize', mark);
  mark();
};

/** Fills host with the spec at src. Needs markdown-it and Prism on the page, and ZenTerm's renderer in vendor. */
export const mountSpec = async (host, { src, items = [], designs = [], vendor = 'vendor' }) => {
  host.classList.add('sp');
  const article = await render(host, await text(src), vendor);
  article.querySelectorAll('a').forEach((a) => { if (!/^https?:/.test(a.getAttribute('href'))) a.replaceWith(a.textContent); });
  linkItems(article, items);
  embedDesigns(article, designs);
  addContents(host, article);
  const refresh = () => {
    fitFrames(article);
    globalThis.zenMarkdown?.redraw();
  };
  refresh();
  addEventListener('resize', refresh);
  host.addEventListener('transitionend', (event) => { if (event.pseudoElement === '::after' && event.target === host) refresh(); });
};
