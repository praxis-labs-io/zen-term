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

    const diagramFences = (md) => {
        const fence = md.renderer.rules.fence;
        md.renderer.rules.fence = (tokens, index, options, env, self) => {
            const code = fence(tokens, index, options, env, self);
            const token = tokens[index];
            if (token.info.trim().split(/\s+/)[0].toLowerCase() !== 'mermaid') return code;
            env.diagrams.push({ source: token.content, line: token.map[0] + 1 });
            return `<figure class="diagram" aria-busy="true">${code}</figure>\n`;
        };
    };

    const callouts = (md) => {
        const marker = /^\[!(note|tip|important|warning|caution)\]$/i;
        md.core.ruler.after('inline', 'callouts', (state) => {
            for (let i = state.tokens.length - 3; i >= 0; i--) {
                const quote = state.tokens[i];
                const inline = state.tokens[i + 2];
                if (quote.type !== 'blockquote_open' || inline.type !== 'inline') continue;
                const [first, lineEnd] = inline.children;
                const kind = first?.type === 'text' && marker.exec(first.content.trim())?.[1].toLowerCase();
                if (!kind || (lineEnd && !['softbreak', 'hardbreak'].includes(lineEnd.type))) continue;
                inline.children.splice(0, 2);
                quote.attrJoin('class', `callout ${kind}`);
                const title = new state.Token('html_block', '', 0);
                title.content = `<p class="callout-title">${kind[0].toUpperCase()}${kind.slice(1)}</p>\n`;
                const emptied = inline.children.length ? 0 : 3;
                state.tokens.splice(i + 1, emptied, title);
            }
        });
    };

    const scrollingTables = (md) => {
        md.renderer.rules.table_open = () => '<div class="table"><table>\n';
        md.renderer.rules.table_close = () => '</table></div>\n';
    };

    const channels = (color) => {
        const hex = /^#([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i.exec(color);
        if (hex) return [...hex.slice(1).map((pair) => parseInt(pair, 16)), 1];
        return (color.match(/[\d.]+/g) || []).map(Number);
    };
    const opaque = (color, behind) => {
        const under = channels(behind);
        const [red, green, blue, alpha] = channels(color);
        const mixed = [red, green, blue].map((value, i) => Math.round(value * alpha + under[i] * (1 - alpha)));
        return `#${mixed.map((value) => value.toString(16).padStart(2, '0')).join('')}`;
    };

    const diagramTheme = () => {
        const style = getComputedStyle(document.documentElement);
        const token = (name) => style.getPropertyValue(`--zen-${name}`).trim();
        const background = token('background');
        if (!background) return {};
        const color = (name) => opaque(token(name), background);
        const palette = [4, 2, 3, 5, 6, 1].map((index) => token(`ansi-${index}`));
        const tint = (solid, alpha) => opaque(`rgb(${channels(solid).slice(0, 3).join(' ')} / ${alpha})`, background);
        const slots = (name, first, count, value) => Object.fromEntries(
            Array.from({ length: count }, (_, i) => [`${name}${first + i}`, value(i)]));
        const fill = (i) => tint(palette[i % palette.length], i < palette.length ? 0.4 : 0.2);
        return {
            darkMode: token('color-scheme') === 'dark',
            background,
            fontFamily: token('font-text'),
            fontSize: token('size-body'),
            primaryColor: color('fill-rest'),
            primaryTextColor: color('ink-normal'),
            primaryBorderColor: color('ink-faint'),
            secondaryColor: color('fill-hover'),
            secondaryTextColor: color('ink-normal'),
            secondaryBorderColor: color('ink-faint'),
            tertiaryColor: color('background'),
            tertiaryTextColor: color('ink-normal'),
            tertiaryBorderColor: color('divider'),
            lineColor: color('ink-muted'),
            textColor: color('ink-normal'),
            titleColor: color('accent'),
            edgeLabelBackground: background,
            noteBkgColor: color('fill-active'),
            noteTextColor: color('ink-normal'),
            noteBorderColor: color('ink-faint'),
            rowOdd: color('fill-rest'),
            rowEven: background,
            critBkgColor: tint(token('ansi-1'), 0.4),
            critBorderColor: token('ansi-1'),
            doneTaskBkgColor: color('fill-active'),
            doneTaskBorderColor: color('ink-faint'),
            altSectionBkgColor: background,
            excludeBkgColor: color('fill-rest'),
            gridColor: color('divider'),
            todayLineColor: token('ansi-1'),
            vertLineColor: token('ansi-4'),
            taskTextClickableColor: color('accent'),
            branchLabelColor: background,
            archEdgeColor: color('ink-muted'),
            archEdgeArrowColor: color('ink-muted'),
            archGroupBorderColor: color('ink-faint'),
            wardleyEvolutionColor: token('ansi-1'),
            radar: { graticuleColor: color('divider') },
            cynefin: {
                cliffColor: token('ansi-1'), complexBg: fill(1), complicatedBg: fill(0),
                chaoticBg: fill(5), clearBg: fill(2), confusionBg: fill(3),
            },
            emUiFill: color('fill-rest'),
            emUiStroke: color('ink-faint'),
            emProcessorFill: fill(3),
            emProcessorStroke: palette[3],
            emReadModelFill: fill(1),
            emReadModelStroke: palette[1],
            emCommandFill: fill(0),
            emCommandStroke: palette[0],
            emEventFill: fill(2),
            emEventStroke: palette[2],
            emSwimlaneBackgroundOdd: color('fill-rest'),
            emSwimlaneBackgroundStroke: color('divider'),
            pieStrokeColor: background,
            pieOuterStrokeColor: background,
            pieOpacity: '1',
            ...slots('pie', 1, 12, fill),
            ...slots('cScale', 0, 12, fill),
            ...slots('cScaleLabel', 0, 12, () => color('ink-normal')),
            ...slots('git', 0, 8, (i) => palette[i % palette.length]),
            ...slots('gitBranchLabel', 0, 8, () => background),
        };
    };

    const post = (message) => window.webkit?.messageHandlers?.zenMarkdown?.postMessage(message);
    const describe = (error) => String((error && error.message) || error);

    const longestSource = 50000;
    const drawsDiagrams = (diagrams) => {
        const page = location.href.split('#')[0];
        const report = (text, line) => post({ error: `Mermaid: ${text}`, source: `${page}:${line}` });
        const fail = (diagram, error) => {
            const text = describe(error);
            const message = document.createElement('p');
            message.className = 'error';
            message.textContent = text;
            diagram.failed = true;
            diagram.figure.replaceChildren(diagram.code, message);
            report(text, diagram.line);
        };
        let loading = null;
        const prepare = async (themeVariables) => {
            if (!globalThis.mermaid) loading ??= post({ load: 'mermaid' });
            await loading;
            mermaid.initialize({
                startOnLoad: false, securityLevel: 'strict', suppressErrorRendering: true, maxTextSize: Infinity,
                theme: 'base', themeVariables, fontFamily: themeVariables.fontFamily,
                fontSize: parseFloat(themeVariables.fontSize),
            });
        };
        let drawnTheme = null;
        let draws = 0;
        const drawAll = async () => {
            const variables = diagramTheme();
            const theme = JSON.stringify(variables);
            if (theme === drawnTheme) return;
            drawnTheme = theme;
            draws += 1;
            const unready = await prepare(variables).then(() => null, (error) => error || 'Mermaid did not load');
            for (const [index, diagram] of diagrams.entries()) {
                if (diagram.failed) continue;
                try {
                    if (unready) throw unready;
                    if (diagram.source.length > longestSource)
                        throw new Error(`The diagram is over ${longestSource} characters.`);
                    const { svg } = await mermaid.render(`zen-diagram-${index}-${draws}`, diagram.source);
                    diagram.figure.innerHTML = svg;
                } catch (error) {
                    fail(diagram, error);
                }
                diagram.figure.removeAttribute('aria-busy');
            }
        };
        let drawing = Promise.resolve();
        return { redraw: () => { drawing = drawing.then(drawAll); }, drawn: () => drawing };
    };

    const md = markdownit({ linkify: true, highlight }).use(taskLists).use(diagramFences).use(callouts).use(scrollingTables);
    const stylesheet = document.createElement('style');
    stylesheet.textContent = setup.stylesheet;
    document.head.append(stylesheet);
    const article = document.createElement('article');
    article.className = 'markdown';
    const diagrams = [];
    article.innerHTML = md.render(source, { diagrams });
    document.body.replaceChildren(article);
    if (!diagrams.length) return;
    const figures = article.querySelectorAll('figure.diagram');
    diagrams.forEach((diagram, index) => {
        diagram.figure = figures[index];
        diagram.code = diagram.figure.firstElementChild;
    });
    globalThis.zenMarkdown = drawsDiagrams(diagrams);
    zenMarkdown.redraw();
})();
