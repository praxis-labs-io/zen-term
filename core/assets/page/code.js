// Numbers and colors the lines of a text file the page shows, and brings the line its address names into view.
(() => {
    const { stylesheet, maxColored, maxNumbered } = globalThis.zenCodeSetup;
    const pre = document.querySelector('body > pre');
    if (!pre) return;
    const source = pre.textContent;
    const language = {
        bash: 'bash', cjs: 'javascript', css: 'css', go: 'go', htm: 'html', html: 'html', js: 'javascript',
        json: 'json', jsx: 'javascript', mjs: 'javascript', plist: 'xml', py: 'python', rs: 'rust', sh: 'bash',
        swift: 'swift', ts: 'typescript', tsx: 'typescript', yaml: 'yaml', yml: 'yaml', zsh: 'bash',
    }[/\.([^./]+)$/.exec(location.pathname)?.[1].toLowerCase()];
    const grammar = source.length <= maxColored ? Prism.languages[language] : undefined;

    const append = (parent, tokens) => {
        let line = parent.lastChild;
        const write = (token, classes) => {
            if (Array.isArray(token)) return token.forEach((part) => write(part, classes));
            if (typeof token !== 'string') {
                return write(token.content, [...classes, token.type, ...[token.alias ?? []].flat()]);
            }
            token.split('\n').forEach((text, index) => {
                if (index > 0) line = parent.appendChild(document.createElement('div'));
                if (!text) return;
                if (!classes.length) return line.append(text);
                const span = line.appendChild(document.createElement('span'));
                span.className = ['token', ...classes].join(' ');
                span.textContent = text;
            });
        };
        write(tokens, []);
    };

    const numbers = () => {
        const text = source.replace(/\r\n/g, '\n').replace(/\n$/, '');
        const lines = document.createElement('pre');
        lines.className = 'source';
        lines.append(document.createElement('div'));
        append(lines, grammar ? Prism.tokenize(text, grammar) : text);
        lines.style.setProperty('--digits', String(lines.childElementCount).length);
        const sheet = new CSSStyleSheet();
        sheet.replaceSync(stylesheet);
        document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
        pre.replaceWith(lines);
        return lines;
    };
    const lines = source.length <= maxNumbered ? numbers() : null;

    const lineStart = (number) => {
        let offset = 0;
        for (let line = 1; line < number; line++) {
            offset = source.indexOf('\n', offset) + 1;
            if (offset === 0) return null;
        }
        const range = document.createRange();
        range.setStart(pre.firstChild, Math.min(offset, pre.firstChild.length));
        return range.getBoundingClientRect();
    };

    const showLine = (scrolls) => {
        lines?.querySelector('.named')?.classList.remove('named');
        const number = Number(/^#L(\d+)$/.exec(location.hash)?.[1] ?? 0);
        if (!number || !source) return;
        const line = lines?.children[number - 1];
        line?.classList.add('named');
        const place = line?.getBoundingClientRect() ?? (lines ? null : lineStart(number));
        if (scrolls && place) scrollBy(0, place.top - innerHeight / 3);
    };
    showLine(performance.getEntriesByType('navigation')[0]?.type === 'navigate');
    addEventListener('hashchange', () => showLine(true));
})();
