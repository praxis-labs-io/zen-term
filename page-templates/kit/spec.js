// Renders a Markdown spec with contents, callouts, tasks, diagrams, live ticket links and design embeds.
import { frame, fitFrames } from './designs.js';

const esc = (s) => String(s ?? '').replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
const CALLOUTS = { NOTE: ['Note', 'info'], TIP: ['Tip', 'positive'], IMPORTANT: ['Important', 'accent'], WARNING: ['Warning', 'warning'], CAUTION: ['Caution', 'destructive'] };
const STATES = {
  queued: ['Queued', 'ink-muted'], ready: ['Ready', 'ink-muted'], waiting: ['Waiting', 'ink-muted'], working: ['In Flight', 'working'], review: ['PR Open', 'done'],
  ship: ['Ready to Ship', 'done'], blocked: ['Blocked', 'blocked'], design: ['Needs Design', 'info'], done: ['Done', 'positive'], canceled: ['Canceled', 'ink-faint'],
};

const loadScript = (src) => new Promise((resolve, reject) => {
  const script = document.createElement('script');
  script.src = src;
  script.onload = resolve;
  script.onerror = () => reject(new Error(`${src} did not load`));
  document.head.append(script);
});

const highlight = (code, language) => {
  const grammar = globalThis.Prism?.languages[language.toLowerCase()];
  return grammar ? Prism.highlight(code, grammar, language) : '';
};

const styleCallouts = (article) => article.querySelectorAll('blockquote').forEach((quote) => {
  const first = quote.querySelector('p');
  const marker = /^\[!(\w+)\]\s*/.exec(first?.textContent || '');
  const [word, role] = CALLOUTS[marker?.[1]] || [];
  if (!word) return;
  first.innerHTML = first.innerHTML.replace(/^\[!\w+\]\s*(<br>)?/, '');
  if (!first.textContent) first.remove();
  const box = document.createElement('aside');
  box.className = 'sp-callout';
  box.style.setProperty('--role', `var(--zen-${role})`);
  box.innerHTML = `<b>${word}</b>${quote.innerHTML}`;
  quote.replaceWith(box);
});

const styleTasks = (article) => article.querySelectorAll('li').forEach((item) => {
  const holder = item.firstElementChild?.tagName === 'P' ? item.firstElementChild : item;
  const text = holder.firstChild;
  const marker = text?.nodeType === Node.TEXT_NODE && /^\s*\[([ xX])\]\s+/.exec(text.data);
  if (!marker) return;
  text.data = text.data.slice(marker[0].length);
  item.classList.add('sp-task');
  item.dataset.done = marker[1] !== ' ';
});

const linkTickets = (article, tickets) => {
  const byId = new Map(tickets.map((ticket) => [ticket.id, ticket]));
  if (!byId.size) return;
  const ids = [...byId.keys()].map((id) => id.replace(/[^\w-]/g, '\\$&')).sort((a, b) => b.length - a.length);
  const pattern = new RegExp(`\\b(${ids.join('|')})\\b(?!-?\\d)`, 'g');
  const walker = document.createTreeWalker(article, NodeFilter.SHOW_TEXT, (node) => (node.parentElement.closest('a, pre, code, h1, h2, h3') ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT));
  const nodes = [];
  while (walker.nextNode()) nodes.push(walker.currentNode);
  nodes.forEach((node) => {
    const html = esc(node.data).replace(pattern, (id) => {
      const ticket = byId.get(id);
      const [word, role] = STATES[ticket.state] || ['', 'ink-faint'];
      return `<a class="sp-ticket" href="${esc(ticket.url)}" title="${esc([ticket.title, word].filter(Boolean).join(' · '))}" style="--role: var(--zen-${role})">${id}</a>`;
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

const drawDiagrams = async (article, src) => {
  const blocks = [...article.querySelectorAll('code.language-mermaid')];
  if (!blocks.length) return;
  await loadScript(src);
  const style = getComputedStyle(document.documentElement);
  const canvas = document.createElement('canvas').getContext('2d', { willReadFrequently: true });
  const color = (name) => {
    canvas.fillStyle = style.getPropertyValue('--zen-background');
    canvas.fillRect(0, 0, 1, 1);
    canvas.fillStyle = style.getPropertyValue(`--zen-${name}`);
    canvas.fillRect(0, 0, 1, 1);
    return `#${[...canvas.getImageData(0, 0, 1, 1).data].slice(0, 3).map((v) => v.toString(16).padStart(2, '0')).join('')}`;
  };
  mermaid.initialize({
    startOnLoad: false, securityLevel: 'strict', suppressErrorRendering: true, theme: 'base',
    themeVariables: {
      darkMode: style.getPropertyValue('--zen-color-scheme').trim() === 'dark', background: color('background'), fontFamily: style.getPropertyValue('--zen-font-text'), fontSize: '13px',
      primaryColor: color('fill-active'), primaryTextColor: color('ink-normal'), primaryBorderColor: color('ink-faint'), secondaryColor: color('fill-hover'), tertiaryColor: color('fill-rest'),
      lineColor: color('ink-muted'), textColor: color('ink-normal'), edgeLabelBackground: color('background'), noteBkgColor: color('fill-active'), noteTextColor: color('ink-normal'), noteBorderColor: color('ink-faint'),
    },
  });
  for (const [index, code] of blocks.entries()) {
    try {
      const { svg } = await mermaid.render(`sp-diagram-${index}`, code.textContent);
      const figure = document.createElement('figure');
      figure.className = 'sp-diagram';
      figure.innerHTML = svg;
      code.parentElement.replaceWith(figure);
    } catch (error) {
      const message = document.createElement('p');
      message.className = 'sp-error';
      message.textContent = error.message;
      code.parentElement.after(message);
      console.error(`Mermaid: ${error.message}`);
    }
  }
};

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

/** Fills host with the spec at src. Needs markdown-it on the page, and Prism for highlighted code. */
export const mountSpec = async (host, { src, tickets = [], designs = [], mermaid = 'vendor/mermaid.min.js' }) => {
  const response = await fetch(src, { cache: 'no-store' });
  if (!response.ok) throw new Error(`${src} did not load: ${response.status}`);
  const article = document.createElement('article');
  article.className = 'sp-article';
  article.innerHTML = markdownit({ linkify: true, highlight }).render(await response.text());
  article.querySelectorAll('a').forEach((a) => { if (!/^https?:/.test(a.getAttribute('href'))) a.replaceWith(a.textContent); });
  article.querySelectorAll('table').forEach((table) => { const box = document.createElement('div'); box.className = 'sp-table'; table.replaceWith(box); box.append(table); });
  styleCallouts(article);
  styleTasks(article);
  linkTickets(article, tickets);
  embedDesigns(article, designs);
  host.classList.add('sp');
  host.replaceChildren(article);
  addContents(host, article);
  fitFrames(article);
  addEventListener('resize', () => fitFrames(article));
  await drawDiagrams(article, mermaid);
};
