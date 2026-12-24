const esc = (s) => String(s ?? '').replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
const data = await (await fetch('data.json', { cache: 'no-store' })).json();
const nav = document.querySelector('nav');
const tabs = [...nav.querySelectorAll('button')];
const panelOf = (tab) => document.getElementById(tab.getAttribute('aria-controls'));
const tabFor = (id) => tabs.find((tab) => tab.getAttribute('aria-controls') === id);

const showTabs = () => {
  const scrolled = new Map();
  let current = tabs[0];
  tabs.forEach((tab) => tab.addEventListener('click', () => {
    scrolled.set(current, scrollY);
    current = tab;
    tabs.forEach((other) => {
      other.setAttribute('aria-pressed', other === tab);
      panelOf(other).hidden = other !== tab;
    });
    dispatchEvent(new Event('resize'));
    scrollTo(0, scrolled.get(tab) ?? 0);
  }));
};

const showSpec = async (src) => {
  const response = await fetch(src, { cache: 'no-store' });
  if (!response.ok) throw new Error(`${src} did not load: ${response.status}`);
  const spec = document.querySelector('#spec');
  spec.innerHTML = markdownit().render(await response.text());
  spec.querySelectorAll('a').forEach((a) => a.replaceWith(a.textContent));
  const headings = [...spec.querySelectorAll('h2, h3')];
  const jump = document.createElement('select');
  jump.setAttribute('aria-label', 'Jump to section');
  jump.add(new Option('Jump to section…', ''));
  headings.forEach((h, i) => jump.add(new Option((h.tagName === 'H3' ? ' · ' : '') + h.textContent, i)));
  jump.addEventListener('change', () => {
    if (jump.value) scrollTo(0, headings[jump.value].offsetTop - nav.offsetHeight - 12);
    jump.value = '';
  });
  const title = spec.querySelector('h1');
  if (title) title.after(jump); else spec.prepend(jump);
  tabFor('spec').hidden = false;
};

const showDesigns = (sets) => {
  const host = document.querySelector('#designs');
  let current = sets[0];
  const board = (b) => `
    <figure class="d-board">
      <figcaption><b>${esc(b.name)}</b>${(b.links || []).map((l) => `<a href="${esc(l.url)}">${esc(l.label)}</a>`).join('')}<a href="${esc(b.src)}">Open board</a></figcaption>
      <div class="d-view"><iframe src="${esc(b.src)}" width="${b.width}" height="${b.height}" scrolling="no" tabindex="-1" title="${esc(b.name)}"></iframe></div>
    </figure>`;
  const layout = () => host.querySelectorAll('.d-view').forEach((view, i) => {
    if (!view.clientWidth) return;
    const { width, height } = current.crop || current.boards[i];
    const scale = Math.min(1, view.clientWidth / width);
    view.style.height = `${height * scale}px`;
    view.firstElementChild.style.transform = `scale(${scale})`;
  });
  const render = () => {
    const bar = sets.length > 1
      ? `<div class="d-bar" role="group" aria-label="Boards">${sets.map((s, i) => `<button data-set="${i}" aria-pressed="${s === current}">${esc(s.name)}</button>`).join('')}</div>`
      : '';
    host.innerHTML = bar + current.boards.map(board).join('');
    layout();
  };
  host.addEventListener('click', (e) => {
    const button = e.target.closest('[data-set]');
    if (button) { current = sets[button.dataset.set]; render(); return; }
    const view = e.target.closest('.d-view');
    if (view) location.href = view.firstElementChild.src;
  });
  addEventListener('resize', layout);
  render();
  tabFor('designs').hidden = false;
};

document.title = data.title;
if (data.link) {
  const link = nav.querySelector('a');
  link.href = data.link.url;
  link.textContent = `${data.link.label} ↗`;
  link.hidden = false;
}
showTabs();
if (data.designs?.length) showDesigns(data.designs);
if (data.spec) await showSpec(data.spec);
