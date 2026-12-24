// Fills a page's header from data.json and returns the data.
export const loadPage = async () => {
  const data = await (await fetch('data.json', { cache: 'no-store' })).json();
  document.title = data.title;
  document.querySelector('.page-head h1').textContent = data.title;
  const summary = document.querySelector('.page-head p');
  summary.textContent = data.summary || '';
  summary.hidden = !data.summary;
  if (data.link) {
    const link = document.querySelector('.page-head a');
    link.href = data.link.url;
    link.textContent = `${data.link.label} ↗`;
    link.hidden = false;
  }
  return data;
};
