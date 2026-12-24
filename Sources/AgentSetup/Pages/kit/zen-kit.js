// zen-kit: renders a shell from the data.json beside it, and warns in the console when a page styles itself off the tokens.
const esc = (s) => String(s ?? '').replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);

const STATES = {
  working: 'In Progress', review: 'In Review', blocked: 'Blocked', todo: 'Todo', backlog: 'Backlog', done: 'Done', canceled: 'Canceled',
};

const header = (d) => `
  <header class="zd-header">
    <div class="zd-eyebrow">${d.eyebrow ? `<span>${esc(d.eyebrow)}</span>` : ''}${d.updated ? `<span>Updated ${esc(d.updated)}</span>` : ''}</div>
    <h1 class="zd-title">${esc(d.title)}</h1>
    ${d.lede ? `<p class="zd-lede">${esc(d.lede)}</p>` : ''}
  </header>`;

const callout = (c) => c ? `<div class="zd-callout" data-state="${esc(c.state || '')}"><div><b>${esc(c.title)}</b> ${esc(c.body)}</div></div>` : '';

const shells = {
  tracker(d) {
    const ROLE = { queued: 'idle', ready: 'idle', waiting: 'idle', working: 'working', review: 'review', ship: 'review', blocked: 'blocked', design: 'design', done: 'done', canceled: 'canceled' };
    const WORD = { queued: 'Queued', ready: 'Ready', waiting: 'Waiting', working: 'In Flight', review: 'In Review', ship: 'Ready to Ship', blocked: 'Blocked', design: 'Needs Design', done: 'Done', canceled: 'Canceled' };
    const ROLEVAR = { idle: 'ink-muted', working: 'working', review: 'done', blocked: 'blocked', design: 'info', done: 'positive', canceled: 'ink-faint' };
    const CI = { running: 'CI Running', green: 'CI Passed', approved: 'Approved', merged: 'Merged' };
    const md = (t) => esc(t).replace(/`([^`]+)`/g, '<code>$1</code>');
    const groups = d.groups || [];
    const items = groups.flatMap((w) => w.items);
    const closed = d.closed || {};
    const n = (states) => items.filter((i) => states.includes(i.state)).length;
    const legend = [
      ['done', (closed.done || 0) + n(['done'])], ['working', n(['working', 'review', 'ship'])],
      ['blocked', n(['blocked'])], ['design', n(['design'])], ['idle', n(['queued', 'ready', 'waiting'])],
    ].filter(([, c]) => c);
    const done = legend.find(([s]) => s === 'done')?.[1] || 0;
    const counts = [
      ['done', 'Done', done], ['working', 'In Flight', n(['working', 'review', 'ship'])],
      [n(['blocked']) ? 'blocked' : 'idle', 'Waiting', n(['blocked', 'waiting'])], ['idle', 'Ready', n(['ready'])], ['design', 'Queued', n(['queued','design'])],
    ];
    const tagsOf = (i) => [
      (i.needsYou || ['ship', 'review'].includes(i.state)) && 'you',
      ['working', 'review', 'ship'].includes(i.state) && 'flight',
      ['blocked', 'waiting'].includes(i.state) && 'blocked',
      i.state === 'design' && 'design', i.state === 'ready' && 'ready',
    ].filter(Boolean).join(' ');
    const filters = [
      ['all', 'All', items.length], ['ready', 'Ready', n(['ready'])], ['you', 'Needs You', items.filter((i) => tagsOf(i).includes('you')).length],
      ['flight', 'In Flight', items.filter((i) => tagsOf(i).includes('flight')).length],
      ['blocked', 'Waiting', items.filter((i) => tagsOf(i).includes('blocked')).length],
      ['design', 'Design', items.filter((i) => tagsOf(i).includes('design')).length],
    ].filter(([, , c], idx) => idx === 0 || c);

    const row = (i) => {
      const role = ROLE[i.state];
      const waits = i.blockedBy?.length && ['waiting', 'blocked'].includes(i.state);
      const ci = i.pr?.ci;
      const [word, tint] =
        ci === 'red' ? ['CI Failed', 'destructive']
        : i.helper?.state === 'blocked' ? ['Helper Blocked', 'blocked']
        : i.label ? [i.label, ROLEVAR[role]]
        : waits ? [`Waits on ${i.blockedBy.join(', ')}`, ROLEVAR[role]]
        : ['working', 'review'].includes(i.state) && CI[ci] ? [CI[ci], ROLEVAR[role]]
        : [['queued', 'ready', 'done'].includes(i.state) ? '' : WORD[i.state], ROLEVAR[role]];
      const assigned = [i.owner, i.due && `Due ${i.due}`].filter(Boolean).join(' · ');
      const secondLine = i.id || word;
      const aside = [
        secondLine && assigned && `<span>${esc(assigned)}</span>`,
        i.priority?.toLowerCase() === 'high' && '<b>High</b>',
        i.model && `<strong>${esc(i.model)}</strong>`,
        i.pr && `#${i.pr.n}` !== i.id && (i.pr.url ? `<a class="zv-pr" href="${esc(i.pr.url)}">#${esc(i.pr.n)}</a>` : `<span class="zv-pr">#${esc(i.pr.n)}</span>`),
      ].filter(Boolean).join('');
      const meta = `${i.id ? `<code>${esc(i.id)}</code>` : ''}${word ? `<span class="zv-state" style="--role: var(--zen-${tint})" title="${esc(word)}">${esc(word)}</span>` : ''}${aside ? `<span class="zv-aside">${aside}</span>` : ''}`;
      const facts = [
        [i.priority, i.size, i.kind].filter(Boolean).join(' · '),
        i.helper && [`Helper ${i.helper.name}`, i.helper.pane && `pane ${i.helper.pane}`, i.helper.word].filter(Boolean).join(' · '),
        i.repo,
        !waits && i.blockedBy?.length && `Waits on ${i.blockedBy.join(', ')}`,
        i.blocks?.length && `Unblocks ${i.blocks.join(', ')}`,
      ].filter(Boolean);
      const body = [
        i.url && `<a href="${esc(i.url)}">${esc(i.id ? `Open ${i.id}` : 'Open')} ↗</a>`,
        i.note && `<p>${md(i.note)}</p>`,
        i.routing && `<p>${i.model ? `<b>${esc(i.model)}:</b> ` : ''}${esc(i.routing)}</p>`,
        i.details?.length && `<ul>${i.details.map((x) => `<li>${md(x)}</li>`).join('')}</ul>`,
        i.branch && `<code>${esc(i.branch)}</code>`,
        facts.length && `<div class="zv-facts">${facts.map((f) => `<span>${esc(f)}</span>`).join('')}</div>`,
      ].filter(Boolean).join('');
      return `
        <li class="zv-row ${body ? 'zv-expands' : ''}" data-id="${esc(i.id || i.title)}" data-state="${i.state}" data-tags="${tagsOf(i)}" aria-expanded="false">
          <div class="zv-hit" ${body ? 'role="button" tabindex="0"' : ''}>
            <i class="zd-dot" style="--role: var(--zen-${tint})" title="${esc(word || WORD[i.state])}"></i>
            <span class="zv-name" title="${esc(i.title)}">${esc(i.title)}</span>
            <span class="zv-side">${!secondLine && assigned ? `<span class="zv-assigned">${esc(assigned)}</span>` : ''}<span class="zv-chev">›</span></span>
            ${meta ? `<div class="zv-meta">${meta}</div>` : ''}
          </div>
          ${body ? `<div class="zv-more"><div><div class="zv-more-body">${body}</div></div></div>` : ''}
        </li>`;
    };
    const ROLEOF = { Running: 'working', Done: 'done', 'Board Done': 'done' };
    const section = (w) => {
      const finished = w.items.filter((i) => i.state === 'done').length;
      const allDone = finished === w.items.length;
      const named = w.title || w.state;
      const head = `<div class="zv-head"><h2>${esc(w.title)}</h2>${w.state ? `<span class="zv-when" style="${w.role ? `--role: var(--zen-${ROLEVAR[w.role] || 'ink-faint'})` : ''}">${esc(w.state)}</span>` : ''}<span class="zv-count">${finished} of ${w.items.length}</span></div>`;
      const inner = `${w.goal ? `<p class="zv-goal">${md(w.goal)}</p>` : ''}<ul class="zv-group">${w.items.map(row).join('')}</ul>`;
      if (!named) return `<section class="zv-section" data-wave>${inner}</section>`;
      return allDone
        ? `<details class="zv-section zv-fold" data-wave><summary>${head}</summary>${inner}</details>`
        : `<section class="zv-section" data-wave>${head}${inner}</section>`;
    };
    const needs = d.needsYou ? `
      <section class="zv-needs"><h2><i class="zd-dot" data-state="done-turn"></i>${esc(d.needsYou.title || 'Needs You')}</h2>
        <ol>${d.needsYou.items.map((x) => `<li><span>${md(x)}</span></li>`).join('')}</ol>
        ${d.needsYou.after ? `<p>${md(d.needsYou.after)}</p>` : ''}</section>` : '';
    const decisions = d.decisions?.length ? `<details class="zv-fold zv-section"><summary><div class="zv-head"><h2>Locked Decisions</h2><span class="zv-count">${d.decisions.length}</span></div></summary>
      <ul class="zv-decisions">${d.decisions.map((x) => `<li>${x.id ? `<b>${esc(x.id)}</b>` : ''}${md(x.text)}</li>`).join('')}</ul></details>` : '';
    const gates = d.gates ? `<section class="zv-section"><div class="zv-head"><h2>${esc(d.gates.title || 'Gates')}</h2><span class="zv-count">${d.gates.items.filter((g) => g.state === 'done').length} of ${d.gates.items.length}</span></div>
      <div class="zv-gates">${d.gates.items.map((g) => `<span><i class="zd-dot" data-state="${esc(g.state || 'idle')}"></i><b>${esc(g.id)}</b>${esc(g.label)}</span>`).join('')}</div></section>` : '';
    const closedList = closed.done || closed.items?.length
      ? `<details class="zv-fold zv-section"><summary><div class="zv-head"><h2>Closed</h2><span class="zv-count">${[closed.done && `${closed.done} done`, closed.other].filter(Boolean).join(' · ')}</span></div></summary>${closed.items?.length ? `<ul class="zv-group">${closed.items.map(row).join('')}</ul>` : ''}</details>` : '';

    queueMicrotask(() => {
      const root = document.querySelector('[data-zen-shell="tracker"]');
      const key = `zen-kit:${location.pathname}`;
      const saved = JSON.parse(sessionStorage.getItem(key) || '{}');
      const state = { filter: saved.filter || 'all', open: new Set(saved.open || []), folds: saved.folds || {} };
      const save = () => sessionStorage.setItem(key, JSON.stringify({ filter: state.filter, open: [...state.open], folds: state.folds }));
      const seg = root.querySelector('.zv-seg');
      const pill = seg.querySelector('.zv-seg-pill');
      const place = (animate) => {
        const b = seg.querySelector(`[data-filter="${state.filter}"]`) || seg.querySelector('button');
        if (!animate) pill.style.transition = 'none';
        pill.style.width = `${b.offsetWidth}px`;
        pill.style.transform = `translateX(${b.offsetLeft}px)`;
        if (!animate) { pill.getBoundingClientRect(); pill.style.transition = ''; }
      };
      const applyFilter = (animate) => {
        seg.querySelectorAll('button').forEach((b) => b.setAttribute('aria-pressed', b.dataset.filter === state.filter));
        root.querySelectorAll('[data-wave] .zv-row').forEach((r) => { r.hidden = state.filter !== 'all' && !r.dataset.tags.split(' ').includes(state.filter); });
        root.querySelectorAll('[data-wave]').forEach((w) => {
          w.hidden = !w.querySelector('.zv-row:not([hidden])');
          if (w.tagName === 'DETAILS' && state.filter !== 'all' && !w.hidden) w.open = true;
        });
        place(animate);
      };
      seg.addEventListener('pointerdown', (e) => {
        const b = e.target.closest('button');
        if (!b || b.dataset.filter === state.filter) return;
        state.filter = b.dataset.filter; save(); applyFilter(true);
      });
      seg.addEventListener('keydown', (e) => {
        if (!['ArrowLeft', 'ArrowRight'].includes(e.key)) return;
        const bs = [...seg.querySelectorAll('button')];
        const at = bs.findIndex((b) => b.dataset.filter === state.filter);
        const next = bs[(at + (e.key === 'ArrowRight' ? 1 : bs.length - 1)) % bs.length];
        state.filter = next.dataset.filter; save(); applyFilter(false); next.focus();
      });
      const toggle = (r) => {
        const open = r.getAttribute('aria-expanded') !== 'true';
        r.setAttribute('aria-expanded', open);
        open ? state.open.add(r.dataset.id) : state.open.delete(r.dataset.id); save();
      };
      root.querySelectorAll('.zv-row.zv-expands').forEach((r) => {
        if (state.open.has(r.dataset.id)) r.setAttribute('aria-expanded', 'true');
        const hit = r.querySelector('.zv-hit');
        hit.addEventListener('click', (e) => { if (!e.target.closest('a')) toggle(r); });
        hit.addEventListener('keydown', (e) => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); toggle(r); } });
      });
      root.querySelectorAll('details.zv-fold').forEach((f, idx) => {
        if (idx in state.folds) f.open = state.folds[idx];
        f.addEventListener('toggle', () => { state.folds[idx] = f.open; save(); });
      });
      const onScroll = () => root.toggleAttribute('data-scrolled', scrollY > 0);
      addEventListener('scroll', onScroll, { passive: true }); onScroll();
      addEventListener('resize', () => place(false));
      applyFilter(false);
    });

    return `
      <header class="zv-top">
        ${d.refs?.length || d.link || d.updated ? `<div class="zv-eyebrow">${(d.refs || []).map((r) => `<span>${esc(r.label)} <code>${esc(r.value)}</code></span>`).join('')}${d.link ? `<a class="zv-link" href="${esc(d.link.url)}">${esc(d.link.label)} ↗</a>` : ''}${d.updated ? `<span class="zv-stamp">${esc(d.updated)}</span>` : ''}</div>` : ''}
        <h1 class="zv-title">${esc(d.title)}</h1>
        <dl class="zv-counts">${counts.map(([st, label, c]) => `<div data-state="${st}"${c ? '' : ' data-zero'}><dt>${label}</dt><dd>${c}</dd></div>`).join('')}</dl>
        <div class="zv-status"><div class="zd-progress">${legend.map(([s, c]) => `<span data-state="${s}" style="flex:${c}"></span>`).join('')}</div>${d.summary ? '' : ''}</div>
        ${d.summary ? `<div class="zv-status">${esc(d.summary)}</div>` : ''}
        <div class="zv-seg" role="group" aria-label="Filter"><span class="zv-seg-pill"></span>${filters.map(([f, l, c]) => `<button data-filter="${f}" aria-pressed="false">${l}<i>${c}</i></button>`).join('')}</div>
      </header>
      ${needs}
      ${groups.map(section).join('')}
      ${gates}
      ${decisions}
      ${closedList}`;
  },

  dashboard(d) {
    const stats = d.stats.map((s) => `
      <div class="zd-card zd-stat">
        <span class="zd-label">${esc(s.label)}</span>
        <span class="zd-value">${esc(s.value)}</span>
        ${s.delta ? `<span class="zd-delta">${esc(s.delta)}</span>` : ''}
      </div>`).join('');
    const chart = (c) => {
      const max = Math.max(...c.bars.map((b) => b.value));
      return `
        <section class="zd-card zd-chart">
          <h2 class="zd-caption">${esc(c.title)}</h2>
          ${c.bars.map((b) => `
            <div class="zd-bar">
              <span class="zd-label">${esc(b.label)}</span>
              <span class="zd-track"><span class="zd-fill" data-state="${esc(b.state || '')}" style="width:${(b.value / max) * 100}%; display:block"></span></span>
              <span class="zd-num">${esc(b.display ?? b.value)}</span>
            </div>`).join('')}
        </section>`;
    };
    const table = (t) => `
      <section>
        <h2 class="zd-caption">${esc(t.title)}</h2>
        <table class="zd-table">
          <thead><tr>${t.columns.map((c, i) => `<th class="${t.numeric?.includes(i) ? 'zd-n' : ''}">${esc(c)}</th>`).join('')}</tr></thead>
          <tbody>${t.rows.map((r) => `<tr>${r.map((v, i) => `<td class="${t.numeric?.includes(i) ? 'zd-n' : ''}">${esc(v)}</td>`).join('')}</tr>`).join('')}</tbody>
        </table>
      </section>`;
    return `${header(d)}<div class="zd-stats">${stats}</div>${callout(d.callout)}${d.charts.map(chart).join('')}${(d.tables || []).map(table).join('')}`;
  },

  wrapup(d) {
    const md = (t) => esc(t).replace(/`([^`]+)`/g, '<code>$1</code>').replace(/\*\*([^*]+)\*\*/g, '<b>$1</b>');
    const section = (title, count, body) => `<section class="zv-section"><div class="zv-head"><h2>${title}</h2><span class="zv-count">${count}</span></div>${body}</section>`;
    const line = (x) => `<li><details class="zr-line"><summary>${x.dot ? `<i class="zd-dot" style="--role: var(--zen-${x.dot})"></i>` : ''}<span class="zr-name">${esc(x.title)}</span><span class="zr-end" ${x.tint ? `style="color: var(--zen-${x.tint})"` : ''}>${esc(x.end)}</span><span class="zv-chev">›</span></summary><div class="zr-body">${x.body}</div></details></li>`;
    const met = d.goals.filter((g) => g.verdict === 'met').length;
    const TINT = { met: 'positive', partly: 'warning', missed: 'destructive' };
    const WORD = { met: 'Met', partly: 'Partly met', missed: 'Missed' };
    const goals = d.goals.map((g) => `<li><span class="zr-label">${esc(g.name)}</span>
      <span class="zr-value"><b>${esc(g.now)}</b><small>was ${esc(g.was)}</small></span>
      <span class="zr-goal"><i class="zd-dot" style="--role: var(--zen-${TINT[g.verdict]})" title="${WORD[g.verdict]}"></i>${esc(g.goal)}</span></li>`).join('');

    const t = d.timeline;
    const minute = (iso) => Date.parse(iso) / 60000;
    const prs = t.prs.map((p) => { const merged = minute(p.merged); return { ...p, open: minute(p.open), green: Math.min(minute(p.green), merged), merged }; });
    const from = Math.min(...prs.map((p) => p.open)), to = Math.max(...prs.map((p) => p.merged));
    const total = (a, b) => prs.reduce((sum, p) => sum + p[b] - p[a], 0);
    const pct = (m) => `${((m - from) / (to - from)) * 100}%`;
    const span = (m) => { const r = Math.round(m); return r >= 60 ? `${Math.floor(r / 60)} h ${r % 60} min` : `${r} min`; };
    const times = (p) => `${span(p.green - p.open)} in CI, ${span(p.merged - p.green)} waiting`;
    const every = [1, 2, 4, 8, 24, 48].find((h) => (to - from) / 60 / h <= 6) || 168;
    const hours = [];
    const tick = new Date(from * 60000);
    tick.setMinutes(0, 0, 0);
    tick.setHours(Math.ceil((tick.getHours() + 1) / every) * every);
    for (; tick.getTime() / 60000 <= to; tick.setHours(tick.getHours() + every)) {
      hours.push({ at: tick.getTime() / 60000, label: every >= 24 ? tick.toLocaleDateString(undefined, { day: 'numeric', month: 'short' }) : `${tick.getHours()}:00` });
    }
    const legend = '<span><i class="zr-ci"></i>In CI</span><span><i class="zr-wait"></i>Green, waiting to merge</span>';
    const chart = `<figure class="zr-chart"><figcaption>All PRs together: ${span(total('green', 'merged'))} waiting, ${span(total('open', 'green'))} in CI</figcaption><div class="zr-legend">${legend}</div>
      <div class="zr-plot">${hours.map((h) => `<span class="zr-tick" style="left:${pct(h.at)}"><em>${h.label}</em></span>`).join('')}
        ${prs.map((p) => `<div class="zr-lane" tabindex="0" aria-label="${esc(`${p.id}: ${times(p)}`)}" data-tip="${esc(`${p.id} · ${times(p)}`)}">
          <span class="zr-bar" style="left:${pct(p.open)}; width:calc(${pct(from + p.merged - p.open)})"><i class="zr-ci" style="flex:${p.green - p.open}"></i>${p.merged - p.green >= 1 ? `<i class="zr-wait" style="flex:${p.merged - p.green}"></i>` : ''}</span>
          ${t.label?.includes(p.id) ? `<em style="right:calc(100% - ${pct(p.open)} + var(--zen-space-6))">${esc(p.id)}</em>` : ''}</div>`).join('')}
      </div><p class="zr-foot">${esc(t.foot)}</p></figure>`;

    const lessons = d.lessons.map((l) => line({ title: l.title, end: l.cost, tint: 'warning', body: `<p>${md(l.what)}</p><p class="zr-change"><b>Next time</b>${md(l.change)}</p>` })).join('');
    const open = d.open.map((o) => line({ title: o.title, dot: o.state || 'ink-faint', end: o.kind, body: `<p>${md(o.why)}</p>${o.id ? `<code>${esc(o.id)}</code>` : ''}` })).join('');
    const byId = new Map(prs.map((p) => [p.id, p]));
    const shipped = d.shipped.map((x) => line({ title: x.title, end: `${x.prs.length} PR${x.prs.length > 1 ? 's' : ''}`, body: x.prs.map((id) => `<p><code>${esc(id)}</code> ${esc(byId.get(id).title)}<small>${times(byId.get(id))}</small></p>`).join('') })).join('');

    queueMicrotask(() => {
      const root = document.querySelector('[data-zen-shell="wrapup"]');
      const key = `zen-kit:${location.pathname}`;
      const saved = JSON.parse(sessionStorage.getItem(key) || '[]');
      const folds = [...root.querySelectorAll('details')];
      folds.forEach((f, i) => {
        f.open = saved.includes(i);
        f.addEventListener('toggle', () => sessionStorage.setItem(key, JSON.stringify(folds.flatMap((x, n) => (x.open ? [n] : [])))));
      });
      const readout = root.querySelector('.zr-legend');
      const show = (e) => { const lane = e.target.closest('.zr-lane'); if (lane) readout.textContent = lane.dataset.tip; };
      const clear = () => { readout.innerHTML = legend; };
      const plot = root.querySelector('.zr-plot');
      plot.addEventListener('pointerover', show);
      plot.addEventListener('pointerleave', clear);
      plot.addEventListener('focusin', show);
      plot.addEventListener('focusout', clear);
    });

    return `
      <header class="zv-head-block">
        <div class="zv-eyebrow"><span>${esc(d.eyebrow)}</span><span class="zv-stamp">${esc(d.stamp || '')}</span></div>
        <h1 class="zv-title">${esc(d.title)}</h1>
        <p class="zr-verdict">${md(d.verdict)}</p>
        <dl class="zv-counts zr-counts">${d.counts.map((c) => `<div data-state="idle"><dt>${esc(c.label)}</dt><dd ${c.state ? `style="color: var(--zen-${c.state})"` : ''}>${esc(c.value)}</dd></div>`).join('')}</dl>
      </header>
      ${d.next?.length ? `<section class="zv-needs"><h2><i class="zd-dot" data-state="done-turn"></i>Do Next</h2><ol>${d.next.map((x) => `<li><span>${md(x)}</span></li>`).join('')}</ol></section>` : ''}
      ${section('Goals', `${met} of ${d.goals.length} met`, `<ul class="zr-goals">${goals}</ul>`)}
      ${section('Where Time Went', '', `${chart}<ul class="zv-group zr-joined">${lessons}</ul>`)}
      ${section('Not Done', d.open.length, `<ul class="zv-group">${open}</ul>`)}
      <details class="zv-section zv-fold"><summary><div class="zv-head"><h2>What Shipped</h2><span class="zv-count">${t.prs.length} PRs</span></div></summary><ul class="zv-group">${shipped}</ul></details>`;
  },

  compare(d) {
    const option = (o) => `
      <article class="zd-option" ${o.pick ? 'data-pick' : ''}>
        <div class="zd-option-head">
          <h3>${esc(o.name)}</h3>
          ${o.pick ? '<span class="zd-pill" data-state="done">Recommended</span>' : ''}
        </div>
        <iframe class="zd-specimen" src="${esc(o.src)}" title="${esc(o.name)}"></iframe>
        <ul class="zd-notes">
          ${(o.pros || []).map((p) => `<li>${esc(p)}</li>`).join('')}
          ${(o.cons || []).map((p) => `<li class="zd-con">${esc(p)}</li>`).join('')}
        </ul>
      </article>`;
    return `${header(d)}${callout(d.callout)}<div class="zd-options">${d.options.map(option).join('')}</div>`;
  },
};

const lint = () => {
  const literal = /#[0-9a-f]{3,8}\b|\b(?:rgb|hsl)a?\(|font-family\s*:\s*(?!inherit)[^;\s]/i;
  for (const sheet of document.styleSheets) {
    if (sheet.href && /\/kit\//.test(sheet.href)) continue;
    let rules;
    try { rules = sheet.cssRules; } catch { continue; }
    for (const rule of rules) {
      const text = rule.cssText.replace(/var\(--zen-[^)]*\)/g, '');
      if (literal.test(text)) console.warn(`zen-kit: "${rule.selectorText || rule.cssText.slice(0, 40)}" sets a literal color or font. Use a --zen-* variable.`);
    }
  }
  for (const el of document.querySelectorAll('[style]')) {
    if (el.closest('[data-zen-shell]') && literal.test(el.getAttribute('style').replace(/var\(--zen-[^)]*\)/g, ''))) {
      console.warn('zen-kit: an inline style sets a literal color or font. Use a --zen-* variable.');
    }
  }
};

for (const root of document.querySelectorAll('[data-zen-shell]')) {
  const shell = shells[root.dataset.zenShell];
  const src = root.dataset.src || 'data.json';
  try {
    const data = await (await fetch(src, { cache: 'no-store' })).json();
    root.classList.add(...(['tracker', 'wrapup'].includes(root.dataset.zenShell) ? ['zv'] : ['zd-page', 'zd-stack']));
    root.innerHTML = shell(data);
    if (data.title) document.title = data.title;
  } catch (error) {
    console.error(`zen-kit: ${src} did not render: ${error.message}`);
    root.innerHTML = `<div class="zd-callout" data-state="blocked"><div><b>${esc(src)} did not render.</b> ${esc(error.message)}</div></div>`;
  }
}
lint();
