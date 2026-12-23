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
            // A field that was ever a password stays unread after a "show password" control makes it a text field.
            const secret = new WeakSet();
            new MutationObserver((records) => {
                for (const record of records) {
                    if (record.oldValue === 'password') secret.add(record.target);
                }
            }).observe(document, {
                attributes: true, attributeFilter: ['type'], attributeOldValue: true, subtree: true,
            });
            const kindOf = (el) => {
                if (secret.has(el)) return null;
                if (el instanceof HTMLTextAreaElement) return 'textarea';
                if (el instanceof HTMLSelectElement) return el.multiple ? null : 'select';
                if (!(el instanceof HTMLInputElement)) return null;
                if (el.type === 'password') secret.add(el);
                return skipped.includes(el.type) ? null : el.type;
            };
            const checks = (kind) => kind === 'checkbox' || kind === 'radio';

            // Radio buttons sharing a name are one field, whose value is the checked one's.
            const fields = () => {
                const found = [];
                const groups = new Map();
                for (const el of document.querySelectorAll('input, textarea, select')) {
                    const kind = kindOf(el);
                    if (!kind) continue;
                    if (kind === 'radio' && el.name) {
                        const owner = groups.get(el.form) || new Map();
                        groups.set(el.form, owner);
                        const group = owner.get(el.name);
                        if (group) {
                            group.els.push(el);
                            continue;
                        }
                        const made = { els: [el], kind: 'radios', id: '', name: el.name, option: '' };
                        owner.set(el.name, made);
                        found.push(made);
                    } else {
                        found.push({ els: [el], kind, id: el.id, name: el.name, option: checks(kind) ? el.value : '' });
                    }
                }
                return found;
            };
            const fieldOf = (target) => {
                if (!(target instanceof Element)) return null;
                const label = target.closest('label');
                const el = kindOf(target) ? target : label && label.control;
                return (el && fields().find((field) => field.els.includes(el))) || null;
            };
            const valueOf = (field) => {
                if (field.kind === 'radios') {
                    const chosen = field.els.find((el) => el.checked);
                    return chosen ? chosen.value : null;
                }
                return checks(field.kind) ? field.els[0].checked : field.els[0].value;
            };
            const initialOf = (field) => {
                const el = field.els[0];
                if (field.kind === 'radios') {
                    const chosen = field.els.find((member) => member.defaultChecked);
                    return chosen ? chosen.value : null;
                }
                if (checks(field.kind)) return el.defaultChecked;
                if (field.kind !== 'select') return el.defaultValue;
                const chosen = Array.from(el.options).find((option) => option.defaultSelected) || el.options[0];
                return chosen ? chosen.value : '';
            };
            const set = (field, value) => {
                if (field.kind === 'radios') {
                    for (const el of field.els) el.checked = value !== null && el.value === value;
                } else if (checks(field.kind)) {
                    field.els[0].checked = value;
                } else {
                    field.els[0].value = value;
                }
            };

            // A field keeps its key across a reload: its id, else its name, else its kind, with its place among the
            // fields sharing that and how many they are. A page that adds or drops one of them matches none, so
            // text never lands in a neighbor's field.
            const keysOf = (described) => {
                const stems = described.map((field) => JSON.stringify(
                    field.id ? ['id', field.id]
                        : field.name ? ['name', field.kind, field.name, field.option]
                        : ['at', field.kind]));
                const totals = new Map();
                for (const stem of stems) totals.set(stem, (totals.get(stem) || 0) + 1);
                const seen = new Map();
                return stems.map((stem) => {
                    const count = seen.get(stem) || 0;
                    seen.set(stem, count + 1);
                    return stem + '#' + count + '/' + totals.get(stem);
                });
            };

            // A kept field goes back where the new document still shows the value it had before the person's edit.
            // One the person has touched since, or that already matches, is done. Any other waits for the page.
            const settle = (kept, fresh) => {
                const puts = [];
                const done = [];
                const flag = (value) => typeof value === 'boolean';
                fresh.forEach((field, index) => {
                    const old = kept.find((entry) => entry.key === field.key);
                    if (!old) return;
                    if (field.touched || flag(field.value) !== flag(old.value) || field.value === old.value) {
                        done.push(old.key);
                    } else if (field.value === old.initial) {
                        puts.push({ index, key: old.key, initial: old.initial, value: old.value });
                    }
                });
                return { puts, done };
            };

            const before = new WeakMap();
            const edited = new Map();
            let waiting = [];
            const editOf = (field) => field.els.find((el) => edited.has(el));
            const note = (event) => {
                const field = event.isTrusted ? fieldOf(event.target) : null;
                if (field && !field.els.some((el) => before.has(el))) before.set(field.els[0], valueOf(field));
            };
            const mark = (event) => {
                const field = event.isTrusted ? fieldOf(event.target) : null;
                if (!field || editOf(field)) return;
                const noted = field.els.find((el) => before.has(el));
                for (const el of edited.keys()) {
                    if (!el.isConnected) edited.delete(el);
                }
                edited.set(field.els[0], noted ? before.get(noted) : initialOf(field));
            };
            for (const name of ['pointerdown', 'keydown', 'focusin', 'beforeinput', 'paste', 'cut', 'dragenter']) {
                window.addEventListener(name, note, true);
            }
            window.addEventListener('input', mark, true);
            window.addEventListener('change', mark, true);

            // Only a text field tells the page, with `input`. A restored choice dispatches nothing, since a page
            // can send or submit on `change`, and the person made that choice once.
            const apply = (field, put) => {
                const was = valueOf(field);
                set(field, put.value);
                if (valueOf(field) !== put.value) {
                    set(field, was);
                    return false;
                }
                before.set(field.els[0], put.initial);
                edited.set(field.els[0], put.initial);
                if (!checks(field.kind) && field.kind !== 'radios' && field.kind !== 'select') {
                    field.els[0].dispatchEvent(new Event('input', { bubbles: true }));
                }
                return true;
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
                        const el = editOf(field);
                        if (!el) return;
                        const initial = edited.get(el);
                        const value = valueOf(field);
                        if (value !== initial) kept.push({ key: keys[index], initial, value });
                    });
                    for (const entry of waiting) {
                        if (!kept.some((other) => other.key === entry.key)) kept.push(entry);
                    }
                    const active = document.activeElement;
                    const at = all.findIndex((field) => field.els.includes(active));
                    let focus = null;
                    if (at >= 0) {
                        focus = { key: keys[at], member: all[at].els.indexOf(active), start: null, end: null };
                        try {
                            focus.start = active.selectionStart;
                            focus.end = active.selectionEnd;
                        } catch {}
                    }
                    return kept.length || focus ? JSON.stringify({ fields: kept, focus }) : null;
                },
                // The page's scripts can add a field, fill a select or set a value after the load, with no DOM
                // change to observe, so the fields still waiting are tried again until `wait` runs out.
                restore(kept, wait) {
                    let focus = kept.focus;
                    let timer = null;
                    waiting = kept.fields;
                    const ends = Date.now() + wait;
                    const stop = () => {
                        clearInterval(timer);
                        waiting = [];
                    };
                    const attempt = () => {
                        const all = fields();
                        const keys = keysOf(all);
                        const fresh = all.map((field, index) => ({
                            key: keys[index], value: valueOf(field), touched: Boolean(editOf(field)),
                        }));
                        const { puts, done } = settle(waiting, fresh);
                        for (const put of puts) {
                            if (apply(all[put.index], put)) done.push(put.key);
                        }
                        waiting = waiting.filter((entry) => !done.includes(entry.key));
                        const at = focus ? keys.indexOf(focus.key) : -1;
                        if (at >= 0) {
                            refocus(all[at].els[focus.member] || all[at].els[0], focus);
                            focus = null;
                        }
                        if ((!waiting.length && !focus) || Date.now() >= ends) stop();
                    };
                    // After the page's own `DOMContentLoaded` listeners, which can fill a field or start listening.
                    const begin = () => setTimeout(() => {
                        timer = setInterval(attempt, 100);
                        attempt();
                    }, 0);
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

    // With `asks`, tells the page a file it loaded changed. A page that cancels `zenchange` takes the change itself, so
    // nothing reloads. Any other answers with what its reload puts back.
    static let asks = """
        \(library)
        if (asks && !window.dispatchEvent(new Event('zenchange', { cancelable: true }))) return { taken: true };
        return { taken: false, scroll: [window.scrollX, window.scrollY], fields: globalThis.zenFields.read() };
        """

    static let restores = """
        \(library)
        globalThis.zenFields.restore(JSON.parse(kept), wait);
        """
}
