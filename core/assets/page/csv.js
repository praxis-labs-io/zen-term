// The rows of delimited text, each the line it starts on and its cells. A field in quotes may hold the delimiter, line
// breaks and doubled quotes. Stops after the row that reaches `limit` cells. `end` is the line after the last row read.
const delimitedRows = (source, delimiter, limit) => {
    const rows = [];
    let at = 0;
    let line = 1;
    let cells = 0;
    const quoted = () => {
        let text = '';
        for (at++; ; at += 2) {
            const close = source.indexOf('"', at);
            const end = close < 0 ? source.length : close;
            text += source.slice(at, end);
            at = end;
            if (source[at + 1] !== '"') break;
            text += '"';
        }
        at = Math.min(at + 1, source.length);
        line += text.match(/\r\n|\r|\n/g)?.length ?? 0;
        return text;
    };
    const plain = () => {
        const start = at;
        while (at < source.length && source[at] !== delimiter && source[at] !== '\n' && source[at] !== '\r') at++;
        return source.slice(start, at);
    };
    while (at < source.length && cells < limit) {
        const row = { line, cells: [] };
        for (;;) {
            row.cells.push((source[at] === '"' ? quoted() : '') + plain());
            if (source[at] !== delimiter) break;
            at++;
        }
        if (source[at] === '\r' && source[at + 1] === '\n') at++;
        at++;
        line++;
        if (row.cells.length === 1 && row.cells[0] === '') continue;
        rows.push(row);
        cells += row.cells.length;
    }
    return { rows, end: line, isWhole: at >= source.length };
};
