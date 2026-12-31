// The body of a function that answers the links a page shows, each with its text and address. It runs in a world of
// its own, so a page that patches the DOM's prototypes cannot change the list.
const loads = ['http:', 'https:', 'file:'];
const links = [];
for (const link of document.links) {
    if (!link.checkVisibility({ visibilityProperty: true })) continue;
    let url;
    try { url = new URL(link.href); } catch { continue; }
    if (!loads.includes(url.protocol)) continue;
    const image = link.querySelector('img[alt]');
    const text = (link.innerText || '').trim()
        || link.getAttribute('aria-label') || link.title || (image ? image.alt : '') || '';
    links.push({ text: text.replace(/\s+/g, ' ').trim(), url: url.href });
}
return links;
