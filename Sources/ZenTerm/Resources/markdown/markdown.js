// Renders the Markdown file the page shows as plain text, in the app's own content world, with a stylesheet that reads the theme.
(() => {
    const setup = globalThis.zenMarkdownSetup;

    const taskLists = (md) => {
        md.core.ruler.after('inline', 'task_lists', (state) => {
            const tokens = state.tokens;
            for (let i = 2; i < tokens.length; i++) {
                const inline = tokens[i];
                if (inline.type !== 'inline' || tokens[i - 1].type !== 'paragraph_open') continue;
                if (tokens[i - 2].type !== 'list_item_open') continue;
                const marker = /^\[([ xX])\][ \t]/.exec(inline.content);
                const first = inline.children[0];
                if (!marker || !first || first.type !== 'text' || !first.content.startsWith(marker[0])) continue;
                first.content = first.content.slice(marker[0].length);
                const box = new state.Token('html_inline', '', 0);
                box.content = marker[1] === ' '
                    ? '<input type="checkbox" disabled> '
                    : '<input type="checkbox" disabled checked> ';
                inline.children.unshift(box);
                tokens[i - 2].attrJoin('class', 'task');
            }
        });
    };

    const source = document.body ? document.body.textContent : '';
    const highlight = (code, language) => {
        const grammar = Prism.languages[language.toLowerCase()];
        return grammar ? Prism.highlight(code, grammar, language.toLowerCase()) : '';
    };
    const md = markdownit({ linkify: true, highlight }).use(taskLists);
    const stylesheet = document.createElement('style');
    stylesheet.textContent = setup.stylesheet;
    document.head.append(stylesheet);
    const article = document.createElement('article');
    article.className = 'markdown';
    article.innerHTML = md.render(source);
    document.body.replaceChildren(article);
})();
