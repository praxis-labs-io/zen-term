// A function of how a message reaches the app, which forwards a page's warnings, errors, uncaught exceptions and failed
// element loads as `{ kind, text, source }`.
(send) => {
    const post = (kind, text, source) => {
        try { send({ kind, text: String(text), source: source || '' }); } catch {}
    };
    const describe = (values) => values.map((value) => {
        if (value instanceof Error) return String(value);
        if (typeof value === 'object' && value !== null) {
            try { return JSON.stringify(value); } catch { return String(value); }
        }
        return String(value);
    }).join(' ');
    for (const [name, kind] of [['warn', 'warning'], ['error', 'error']]) {
        const original = console[name];
        console[name] = function (...values) {
            try { post(kind, describe(values)); } catch {}
            return original.apply(this, values);
        };
    }
    addEventListener('error', (event) => {
        const target = event.target;
        if (target instanceof Element) {
            const url = target.currentSrc || target.src || target.href || '';
            post('load', `${target.tagName.toLowerCase()} did not load`, url);
            return;
        }
        const at = event.filename ? `${event.filename}:${event.lineno}` : '';
        post('exception', event.message || describe([event.error]), at);
    }, true);
    addEventListener('unhandledrejection', (event) => {
        post('exception', `Unhandled rejection: ${describe([event.reason])}`, '');
    });
}
