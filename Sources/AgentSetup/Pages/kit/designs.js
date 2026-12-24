// Presents finished designs: every board at a glance, then one at a time with its views and notes.
const esc = (s) => String(s ?? '').replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
const md = (s) => esc(s).replace(/`([^`]+)`/g, '<code>$1</code>');
const slug = (s) => s.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '');
const STATUS = { final: ['Final', 'positive'], proposed: ['Proposed', 'info'], changed: ['Changed', 'warning'], open: ['Open Question', 'blocked'] };

const statusMark = (status) => {
  const [word, role] = STATUS[status] || [];
  return word ? `<span class="ds-status" style="--role: var(--zen-${role})">${word}</span>` : '';
};

/** The HTML for one view of a board. Call fitFrames after it is in the page. */
export const frame = (view, title, loading = 'lazy') => {
  const { x = 0, y = 0, width, height } = view.crop || view;
  return `<div class="ds-frame" data-crop="${x},${y},${width},${height}"><iframe src="${esc(view.src)}" width="${view.width}" height="${view.height}" loading="${loading}" onload="this.dataset.loaded = true" scrolling="no" tabindex="-1" title="${esc(title)}"></iframe></div>`;
};

/** Scales every frame under root to its container's width. */
export const fitFrames = (root) => root.querySelectorAll('.ds-frame').forEach((box) => {
  const parent = box.parentElement;
  const style = getComputedStyle(parent);
  const available = parent.clientWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight);
  if (!(available > 0)) return;
  const [x, y, width, height] = box.dataset.crop.split(',').map(Number);
  const scale = Math.min(1, available / width);
  box.style.width = `${width * scale}px`;
  box.style.height = `${height * scale}px`;
  box.firstElementChild.style.transform = `scale(${scale}) translate(${-x}px, ${-y}px)`;
});

/** Fills host with the groups of boards. The open board is kept in the address as #design=<slug>. */
export const mountDesigns = (host, { groups }) => {
  const boards = groups.flatMap((group) => group.boards.map((board) => ({ ...board, group: group.name, slug: slug(`${group.name} ${board.name}`) })));
  let viewName = null;
  let overviewScroll = 0;

  const overview = () => `
    <div class="ds-overview">${groups.map((group) => `
      <section>
        <header><h2>${esc(group.name)}</h2><span>${group.boards.length}</span></header>
        ${group.summary ? `<p>${md(group.summary)}</p>` : ''}
        <div class="ds-grid">${boards.filter((board) => board.group === group.name).map((board) => `
          <button class="ds-card" data-open="${board.slug}">
            <span class="ds-thumb">${frame(board.views[0], board.name)}</span>
            <span class="ds-name">${esc(board.name)}${statusMark(board.status)}</span>
          </button>`).join('')}</div>
      </section>`).join('')}</div>`;

  const detail = (board) => {
    const at = boards.indexOf(board);
    const view = board.views.find((v) => v.name === viewName) || board.views[0];
    const step = (to, label, glyph) => `<button class="ds-step" aria-label="${label}" title="${label}" ${boards[to] ? `data-open="${boards[to].slug}"` : 'disabled'}>${glyph}</button>`;
    return `
      <div class="ds-detail">
        <div class="ds-bar">
          <button class="ds-back" data-back>‹ All Designs</button>
          <span class="ds-at">${at + 1} of ${boards.length}</span>${step(at - 1, 'Previous', '‹')}${step(at + 1, 'Next', '›')}
        </div>
        <header>
          <span class="ds-group">${esc(board.group)}</span>
          <h2>${esc(board.name)}${statusMark(board.status)}</h2>
          ${board.summary ? `<p>${md(board.summary)}</p>` : ''}
        </header>
        <div class="ds-tools">
          ${board.views.length > 1 ? `<div class="zv-seg" role="group" aria-label="View">${board.views.map((v) => `<button data-view="${esc(v.name)}" aria-pressed="${v === view}">${esc(v.name)}</button>`).join('')}</div>` : ''}
          <a href="${esc(view.src)}">Open Full Size</a>
        </div>
        <div class="ds-body" data-beside="${(view.crop || view).width <= 1200}">
        <div class="ds-stage"><div>${frame(view, board.name, 'eager')}</div></div>
        ${board.notes?.length ? `<ol class="ds-notes">${board.notes.map((n) => `<li><b>${md(n.title)}</b><p>${md(n.text)}</p></li>`).join('')}</ol>` : ''}
        </div>
        ${board.links?.length ? `<p class="ds-links">${board.links.map((l) => `<a href="${esc(l.url)}">${esc(l.label)}</a>`).join('')}</p>` : ''}
      </div>`;
  };

  const openBoard = () => boards.find((board) => location.hash === `#design=${board.slug}`);
  const render = () => {
    const board = openBoard();
    host.classList.add('ds');
    host.innerHTML = board ? detail(board) : overview();
    fitFrames(host);
  };
  const go = (hash) => {
    if (!openBoard()) overviewScroll = scrollY;
    history.replaceState(null, '', hash || location.pathname + location.search);
    render();
    scrollTo(0, hash ? 0 : overviewScroll);
  };

  host.addEventListener('click', (event) => {
    const button = event.target.closest('button');
    if (!button) return;
    if (button.dataset.open) go(`#design=${button.dataset.open}`);
    if ('back' in button.dataset) go('');
    if (button.dataset.view) { viewName = button.dataset.view; render(); }
  });
  addEventListener('keydown', (event) => {
    const board = openBoard();
    if (!board || !host.offsetParent || event.metaKey || event.ctrlKey || event.altKey || event.target.closest('input, textarea, select')) return;
    if (event.key === 'Escape') return go('');
    const next = boards[boards.indexOf(board) + ({ ArrowRight: 1, ArrowLeft: -1 }[event.key] || NaN)];
    if (next) go(`#design=${next.slug}`);
  });
  addEventListener('resize', () => fitFrames(host));
  render();
};
