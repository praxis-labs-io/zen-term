// What a document shows, read the same way by each script a page runs that needs to know.
globalThis.zenDocument ??= Object.freeze({
    // A Markdown path a server answers with its own HTML keeps that page.
    rendersMarkdown: () =>
        /\.(md|markdown)$/i.test(location.pathname)
        && ['text/plain', 'text/markdown', 'text/x-markdown'].includes(document.contentType),
    // An image, a video, a sound or text, but no page an author wrote and no Markdown the renderer replaces.
    showsFile: () =>
        (/^(image|video|audio|text)\//.test(document.contentType) || document.contentType === 'application/json')
        && !['text/html', 'text/xml'].includes(document.contentType)
        && !zenDocument.rendersMarkdown(),
    // Text the code renderer numbers and colors.
    showsCode: () =>
        ['text/plain', 'text/css', 'text/javascript', 'application/json'].includes(document.contentType)
        && !zenDocument.rendersMarkdown(),
    // A CSV or TSV file the table renderer lays out.
    showsTable: () =>
        /\.(csv|tsv)$/i.test(location.pathname)
        && ['text/csv', 'text/tab-separated-values', 'text/plain'].includes(document.contentType),
});
