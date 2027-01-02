// The scripts that read where a page is scrolled and put a reloaded page back there. They share the client world with
// an element capture, which scrolls the page while it draws.
enum PageScrollScripts {
    // A panel is found by an id only it has, else by the tag and class of each element down to it. Like siblings are
    // told apart by how their text starts, never by their order, since an edit can put another panel in a place.
    private static let finds = """
        const kind = (node) => `${node.localName} ${node.getAttribute('class') ?? ''}`;
        const withID = (id) => [...document.querySelectorAll(`[id="${CSS.escape(id)}"]`)];
        const textStart = (node) => {
            const texts = document.createTreeWalker(node, NodeFilter.SHOW_TEXT);
            let text = '';
            while (text.length < 80 && texts.nextNode()) text += texts.currentNode.data.replace(/\\s+/g, '');
            return text.slice(0, 80);
        };
        const pathTo = (panel) => {
            const path = [];
            for (let node = panel; node !== document.body; node = node.parentElement) {
                if (!node) return null;
                if (node.id && withID(node.id).length === 1) return [{ id: node.id, tag: node.localName }, ...path];
                const alike = [...(node.parentElement?.children ?? [])].filter((other) => kind(other) === kind(node));
                const text = textStart(node);
                const distinct = text && alike.filter((other) => textStart(other) === text).length === 1;
                path.unshift({ kind: kind(node), alone: alike.length === 1, text: distinct ? text : null });
            }
            return path;
        };
        const only = (nodes) => nodes.length === 1 ? nodes[0] : null;
        const panelAt = (path) => {
            let node = document.body;
            for (const step of path) {
                if (!node) return null;
                if (step.id) {
                    node = only(withID(step.id).filter((found, _, all) => all.length === 1 && found.localName === step.tag));
                    continue;
                }
                const alike = [...node.children].filter((child) => kind(child) === step.kind);
                if (step.alone && alike.length === 1) node = alike[0];
                else node = step.text ? only(alike.filter((child) => textStart(child) === step.text)) : null;
            }
            return node;
        };
        """

    // An element capture in flight has scrolled the page, and keeps the offsets it will put back. A restore in flight
    // still owes some areas their place.
    static let reads =
        finds + """
            const capture = globalThis.zenElementCapture;
            const owed = globalThis.zenReloadScroll?.owed() ?? { panels: [] };
            const captured = new Map((capture?.before ?? []).map(([node, left, top]) => [node, [left, top]]));
            const panels = owed.panels.map(({ path, offset }) => ({ path, offset }));
            const known = new Set(owed.panels.map(({ node }) => node));
            const scrolls = (overflow) => overflow === 'auto' || overflow === 'scroll';
            for (const node of document.querySelectorAll('*')) {
                if (node === document.documentElement || node === document.scrollingElement || known.has(node)) continue;
                const offset = captured.get(node) ?? [node.scrollLeft, node.scrollTop];
                if (!offset[0] && !offset[1]) continue;
                const style = getComputedStyle(node);
                if (!(offset[0] && scrolls(style.overflowX)) && !(offset[1] && scrolls(style.overflowY))) continue;
                const path = pathTo(node);
                if (path) panels.push({ path, offset });
            }
            return JSON.stringify({ page: owed.page ?? capture?.offset ?? [scrollX, scrollY], panels });
            """

    // WebKit puts its own offset back between the load event and the end of the load, unless the page set its scroll
    // restoration to manual, so only a move at another time is the page's own.
    static let restores =
        finds + """
            const { page, panels } = JSON.parse(saved);
            const watched = 5000;
            const near = (a, b) => Math.abs(a - b) <= 1;
            const at = (node) => [node.scrollLeft, node.scrollTop];
            const areas = panels.map(({ path, offset }) => ({ path, offset, find: () => panelAt(path) }));
            areas.unshift({ offset: page, isPage: true, find: () => document.scrollingElement });
            const listeners = new AbortController();
            const observer = new MutationObserver(() => {
                if (performance.now() - ranAt > 16) placeAll();
            });
            let webKitMoves = true;
            let ranAt = -Infinity;
            let until = 0;
            let timer = null;

            const isShorter = (area, now) => {
                const { node, last } = area;
                const most = [node.scrollWidth - node.clientWidth, node.scrollHeight - node.clientHeight];
                return now.every((value, axis) => near(value, last[axis])
                    || (Math.abs(value) < Math.abs(last[axis]) && Math.abs(value) >= most[axis] - 1));
            };
            const isWebKits = (area) =>
                area.isPage && webKitMoves && (history.scrollRestoration !== 'manual' || location.hash !== '');
            const place = (area) => {
                if (area.left) return;
                const node = area.find();
                if (!node) return;
                if (node !== area.node) Object.assign(area, { node, last: [0, 0] });
                if (!isShorter(area, at(node)) && !isWebKits(area)) {
                    area.left = true;
                    return;
                }
                node.scrollTo({ left: area.offset[0], top: area.offset[1], behavior: 'instant' });
                area.last = at(node);
            };
            const placeAll = () => {
                if (globalThis.zenElementCapture) return false;
                areas.forEach(place);
                ranAt = performance.now();
                return true;
            };
            const pause = () => {
                clearInterval(timer);
                timer = null;
                observer.disconnect();
            };
            const end = () => {
                pause();
                listeners.abort();
                delete globalThis.zenReloadScroll;
            };
            let settled = false;
            const tick = () => {
                if (placeAll() && settled) webKitMoves = false;
                if (performance.now() < until) return;
                if (settled) end();
                else pause();
            };
            const watch = () => {
                until = performance.now() + watched;
                if (timer === null) {
                    timer = setInterval(tick, 100);
                    observer.observe(document, { childList: true, subtree: true, characterData: true });
                }
                tick();
            };
            const start = () => {
                watch();
                if (document.readyState !== 'complete') webKitMoves = false;
            };
            globalThis.zenReloadScroll = {
                settle: () => {
                    settled = true;
                    watch();
                },
                owed: () => {
                    const short = timer === null ? [] : areas.filter(({ left, node, last, offset }) =>
                        !left && !(node?.isConnected && last.every((value, axis) => near(value, offset[axis]))));
                    return { page: short.find(({ isPage }) => isPage)?.offset, panels: short.filter(({ path }) => path) };
                },
            };
            const options = { capture: true, passive: true, signal: listeners.signal };
            for (const name of ['wheel', 'touchstart', 'pointerdown', 'mousedown', 'keydown']) {
                addEventListener(name, (event) => { if (event.isTrusted) end(); }, options);
            }
            addEventListener('pagehide', end, options);
            addEventListener('load', () => {
                watch();
                webKitMoves = true;
            }, { once: true, signal: listeners.signal });
            if (document.readyState === 'loading') {
                document.addEventListener('DOMContentLoaded', start, { once: true, signal: listeners.signal });
            } else {
                start();
            }
            """

    static let settles = "globalThis.zenReloadScroll?.settle(); null"
}
