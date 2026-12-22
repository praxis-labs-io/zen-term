import WebKit

// Keeps what a person typed or chose in a served page across the reload a changed file causes. A script in the client
// world, which the page's scripts cannot reach, notes a field's value before the person changes it. The reload reads
// the fields the person changed, and the new document takes them back where it still gives the field the value it had
// before the edit, so a value the page changed since stands.
@MainActor
enum PageFieldCarry {
    // How long a new document's scripts have to add a field the person had changed.
    static let lateFieldWait = 5000

    // Defines itself once per document: a load's user script and each later call share one `zenFields`.
    static let library = """
        (() => {
            if (globalThis.zenFields) return;
            const skipped = ['password', 'file', 'hidden', 'submit', 'button', 'reset', 'image'];
            const kindOf = (el) => {
                if (el instanceof HTMLTextAreaElement) return 'textarea';
                if (el instanceof HTMLSelectElement) return el.multiple ? null : 'select';
                if (el instanceof HTMLInputElement) return skipped.includes(el.type) ? null : el.type;
                return null;
            };
            const checks = (kind) => kind === 'checkbox' || kind === 'radio';
            const valueOf = (el, kind) => (checks(kind) ? el.checked : el.value);
            const initialOf = (el, kind) => {
                if (checks(kind)) return el.defaultChecked;
                if (kind !== 'select') return el.defaultValue;
                const chosen = Array.from(el.options).find((option) => option.defaultSelected) || el.options[0];
                return chosen ? chosen.value : '';
            };
            const fields = () => {
                const found = [];
                for (const el of document.querySelectorAll('input, textarea, select')) {
                    const kind = kindOf(el);
                    if (!kind) continue;
                    found.push({ el, kind, id: el.id, name: el.name, option: kind === 'radio' ? el.value : '' });
                }
                return found;
            };

            // A field keeps its key across a reload: its id, else its name, else its place among fields of its kind.
            const keysOf = (described) => {
                const seen = new Map();
                return described.map((field) => {
                    const stem = JSON.stringify(
                        field.id ? ['id', field.id]
                            : field.name ? ['name', field.kind, field.name, field.option]
                            : ['at', field.kind]);
                    const count = seen.get(stem) || 0;
                    seen.set(stem, count + 1);
                    return stem + '#' + count;
                });
            };

            // A kept field goes back where the new document still shows the value it had before the person's edit.
            // One the person has touched since, or that already matches, is done. Any other waits for the page.
            const settle = (kept, fresh) => {
                const puts = [];
                const done = [];
                fresh.forEach((field, index) => {
                    const old = kept.find((entry) => entry.key === field.key);
                    if (!old) return;
                    if (field.touched || typeof field.value !== typeof old.value || field.value === old.value) {
                        done.push(old.key);
                    } else if (field.value === old.initial) {
                        puts.push({ index, initial: old.initial, value: old.value });
                        done.push(old.key);
                    }
                });
                return { puts, done };
            };

            const before = new WeakMap();
            const edited = new Map();
            let waiting = [];
            const fieldFrom = (target) => {
                if (!(target instanceof Element)) return null;
                if (kindOf(target)) return target;
                const label = target.closest('label');
                return label && label.control && kindOf(label.control) ? label.control : null;
            };
            const group = (el) => {
                if (kindOf(el) !== 'radio' || !el.name) return [el];
                return fields()
                    .filter((field) => field.kind === 'radio' && field.name === el.name && field.el.form === el.form)
                    .map((field) => field.el);
            };
            const note = (event) => {
                const el = event.isTrusted ? fieldFrom(event.target) : null;
                if (!el) return;
                for (const member of group(el)) {
                    if (!before.has(member)) before.set(member, valueOf(member, kindOf(member)));
                }
            };
            const mark = (event) => {
                const el = event.isTrusted ? fieldFrom(event.target) : null;
                if (!el) return;
                for (const member of group(el)) {
                    if (edited.has(member)) continue;
                    edited.set(member, before.has(member) ? before.get(member) : initialOf(member, kindOf(member)));
                }
            };
            for (const name of ['pointerdown', 'keydown', 'focusin', 'beforeinput', 'paste', 'cut', 'dragenter']) {
                window.addEventListener(name, note, true);
            }
            window.addEventListener('input', mark, true);
            window.addEventListener('change', mark, true);

            const apply = (field, put) => {
                const { el, kind } = field;
                const was = valueOf(el, kind);
                if (checks(kind)) el.checked = put.value; else el.value = put.value;
                if (valueOf(el, kind) !== put.value) {
                    if (checks(kind)) el.checked = was; else el.value = was;
                    return;
                }
                before.set(el, put.initial);
                edited.set(el, put.initial);
                if (kind === 'radio' && !put.value) return;
                el.dispatchEvent(new Event('input', { bubbles: true }));
                if (checks(kind) || kind === 'select') el.dispatchEvent(new Event('change', { bubbles: true }));
            };
            const refocus = (el, focus) => {
                if (document.activeElement && document.activeElement !== document.body) return;
                el.focus({ preventScroll: true });
                if (focus.start === null) return;
                try { el.setSelectionRange(focus.start, focus.end); } catch {}
            };

            globalThis.zenFields = {
                keysOf,
                settle,
                read() {
                    const all = fields();
                    const keys = keysOf(all);
                    const kept = [];
                    all.forEach((field, index) => {
                        if (!edited.has(field.el)) return;
                        const initial = edited.get(field.el);
                        const value = valueOf(field.el, field.kind);
                        if (value !== initial) kept.push({ key: keys[index], initial, value });
                    });
                    for (const entry of waiting) {
                        if (!kept.some((other) => other.key === entry.key)) kept.push(entry);
                    }
                    const active = document.activeElement;
                    const at = all.findIndex((field) => field.el === active);
                    let focus = null;
                    if (at >= 0) {
                        focus = { key: keys[at], start: null, end: null };
                        try {
                            focus.start = active.selectionStart;
                            focus.end = active.selectionEnd;
                        } catch {}
                    }
                    return kept.length || focus ? JSON.stringify({ fields: kept, focus }) : null;
                },
                restore(kept, wait) {
                    let focus = kept.focus;
                    let timer = null;
                    waiting = kept.fields;
                    const observer = new MutationObserver(() => attempt());
                    const stop = () => {
                        observer.disconnect();
                        clearTimeout(timer);
                        waiting = [];
                    };
                    const attempt = () => {
                        const all = fields();
                        const keys = keysOf(all);
                        const fresh = all.map((field, index) => ({
                            key: keys[index], value: valueOf(field.el, field.kind), touched: edited.has(field.el),
                        }));
                        const { puts, done } = settle(waiting, fresh);
                        for (const put of puts) apply(all[put.index], put);
                        waiting = waiting.filter((entry) => !done.includes(entry.key));
                        const at = focus ? keys.indexOf(focus.key) : -1;
                        if (at >= 0) {
                            refocus(all[at].el, focus);
                            focus = null;
                        }
                        if (!waiting.length && !focus) stop();
                    };
                    const begin = () => {
                        attempt();
                        if (!waiting.length && !focus) return;
                        observer.observe(document, { childList: true, subtree: true });
                        timer = setTimeout(stop, wait);
                    };
                    if (document.readyState === 'loading') {
                        document.addEventListener('DOMContentLoaded', begin, { once: true });
                    } else {
                        begin();
                    }
                },
            };
        })();
        """

    static let tracksFields = WKUserScript(
        source: library, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient)

    // Tells the page a file it loaded changed. A page that cancels `zenchange` takes the change itself, so nothing
    // reloads. Any other answers with what its reload puts back.
    static let asks = """
        \(library)
        if (!window.dispatchEvent(new Event('zenchange', { cancelable: true }))) return { taken: true };
        return { taken: false, scroll: [window.scrollX, window.scrollY], fields: globalThis.zenFields.read() };
        """

    static let restores = """
        \(library)
        globalThis.zenFields.restore(JSON.parse(kept), wait);
        """
}
