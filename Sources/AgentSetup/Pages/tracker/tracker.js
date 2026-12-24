import { mountDesigns } from './kit/designs.js';
import { mountSpec } from './kit/spec.js';

const data = await (await fetch('data.json', { cache: 'no-store' })).json();
const nav = document.querySelector('nav');
const tabs = [...nav.querySelectorAll('button')];
const panelOf = (tab) => document.getElementById(tab.getAttribute('aria-controls'));
const tabFor = (id) => tabs.find((tab) => tab.getAttribute('aria-controls') === id);
const savedTab = `tracker-tab:${location.pathname}`;
const scrolled = new Map();
let current = tabs[0];

const show = (tab) => {
  scrolled.set(current, scrollY);
  current = tab;
  sessionStorage.setItem(savedTab, tab.getAttribute('aria-controls'));
  tabs.forEach((other) => {
    other.setAttribute('aria-pressed', other === tab);
    panelOf(other).hidden = other !== tab;
  });
  dispatchEvent(new Event('resize'));
  scrollTo(0, scrolled.get(tab) ?? 0);
};

document.title = data.title;
nav.hidden = !data.spec && !data.designs?.length;
if (data.link) {
  const link = nav.querySelector('a');
  link.href = data.link.url;
  link.textContent = `${data.link.label} ↗`;
  link.hidden = false;
}
tabs.forEach((tab) => tab.addEventListener('click', () => show(tab)));
tabFor('spec').hidden = !data.spec;
tabFor('designs').hidden = !data.designs?.length;
if (data.designs?.length) mountDesigns(document.querySelector('#designs'), { groups: data.designs });
const start = tabFor(location.hash.startsWith('#design=') ? 'designs' : sessionStorage.getItem(savedTab));
if (start && !start.hidden) show(start);
if (data.spec) {
  await mountSpec(document.querySelector('#spec'), { src: data.spec, items: (data.groups || []).flatMap((group) => group.items), designs: data.designs || [] });
}
