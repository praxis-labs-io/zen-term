// Shows a CSV or TSV file's text as a table, its first row the header, and brings the row on the line its address names
// into view.
(() => {
    const { stylesheet, maxCells } = globalThis.zenTableSetup;
    const pre = document.querySelector('body > pre');
    const delimiter = /\.tsv$/i.test(location.pathname) ? '\t' : ',';
    const { rows, end, isWhole } = delimitedRows(pre?.textContent ?? '', delimiter, maxCells);
    if (!rows.length) return;

    const add = (parent, name, text) => {
        const element = parent.appendChild(document.createElement(name));
        if (text !== undefined) element.textContent = text;
        return element;
    };
    const page = document.createElement('main');
    page.className = 'sheet';
    const table = add(page, 'table');
    const drawn = rows.map(({ cells }, index) => {
        const row = add(index < 2 ? add(table, index ? 'tbody' : 'thead') : table.tBodies[0], 'tr');
        cells.forEach((cell) => add(row, index ? 'td' : 'th', cell));
        return row;
    });
    if (!isWhole) add(page, 'p', `Showing the first ${(rows.length - 1).toLocaleString()} rows.`);

    const sheet = new CSSStyleSheet();
    sheet.replaceSync(stylesheet);
    document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
    pre.replaceWith(page);

    const showLine = (scrolls) => {
        table.querySelector('.named')?.classList.remove('named');
        const line = Number(/^#L(\d+)$/.exec(location.hash)?.[1] ?? 0);
        const row = line < end ? drawn[rows.findLastIndex((row) => row.line <= line)] : undefined;
        row?.classList.add('named');
        if (scrolls && row) scrollBy(0, row.getBoundingClientRect().top - innerHeight / 3);
    };
    showLine(performance.getEntriesByType('navigation')[0]?.type === 'navigate');
    addEventListener('hashchange', () => showLine(true));
})();
