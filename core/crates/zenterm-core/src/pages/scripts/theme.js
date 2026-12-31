// Sets the theme's `--zen-*` variables on a page's root, and the base stylesheet once the page declares
// `<meta name="zen-theme" content="base">`, from a content world of its own. A file shown on its own takes the file
// stylesheet. Adopted sheets leave the page's DOM as the page wrote it. Runs after documents.js, with `zenThemeSetup`
// holding `theme`, `base`, `file` and `when`, which is `always` or `markdown`.
(() => {
    const setup = globalThis.zenThemeSetup;
    if (!setup || (setup.when === 'markdown' && !zenDocument.rendersMarkdown())) return;
    const variables = new CSSStyleSheet();
    const base = new CSSStyleSheet();
    const file = new CSSStyleSheet();
    const isFile = setup.file && zenDocument.showsFile();
    if (isFile) file.replaceSync(setup.file);
    const adopt = (sheet) => {
        if (!document.adoptedStyleSheets.includes(sheet))
            document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
    };
    let wantsBase = false;
    const adoptAll = () => {
        adopt(variables);
        if (wantsBase) adopt(base);
        if (isFile) adopt(file);
    };
    globalThis.zenTheme = {
        apply(values) {
            const declarations = Object.entries(values).map(([name, value]) => `${name}: ${value};`);
            variables.replaceSync(`:root { ${declarations.join(' ')} }`);
            adoptAll();
        },
    };
    zenTheme.apply(setup.theme);
    document.addEventListener('DOMContentLoaded', adoptAll, { once: true });
    addEventListener('load', adoptAll, { once: true });
    if (!setup.base) return;
    const declaresBase = () => [...document.querySelectorAll('meta[name="zen-theme"]')]
        .some((meta) => meta.content.split(/\s+/).includes('base'));
    const adoptBase = () => {
        if (!declaresBase()) return false;
        base.replaceSync(setup.base);
        wantsBase = true;
        adopt(base);
        return true;
    };
    if (adoptBase()) return;
    const watch = new MutationObserver(() => {
        if (adoptBase() || document.body) watch.disconnect();
    });
    watch.observe(document, { childList: true, subtree: true });
})();
