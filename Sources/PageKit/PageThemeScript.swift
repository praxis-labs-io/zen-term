import WebKit

// Sets the theme's `--zen-*` variables on a page's root, and the base stylesheet once the page declares
// `<meta name="zen-theme" content="base">`, from a content world of its own. A file WebKit shows in a page it makes
// itself takes the file stylesheet. Adopted sheets leave the page's DOM as the page wrote it.
enum PageThemeScript {
    static let world = WKContentWorld.world(name: "theme")

    static let marker = "zenThemeSetup"

    static let applies = "if (globalThis.zenTheme) zenTheme.apply(values);"

    // An image, a video, a sound or text, but no page an author wrote and no Markdown the renderer replaces.
    static let showsFile = """
        (/^(image|video|audio|text)\\//.test(document.contentType) || document.contentType === 'application/json')
            && !['text/html', 'text/xml'].includes(document.contentType)
            && !(\(PageMarkdown.rendersDocument))
        """

    // `when` is a script expression the document must meet to take the theme, as a Markdown path must hold text.
    static func userScript(
        theme: [String: String], base: String?, file: String? = nil, when condition: String = "true"
    ) -> WKUserScript {
        let setup: [String: Any] = ["theme": theme, "base": base ?? "", "file": file ?? ""]
        let json = (try? JSONSerialization.data(withJSONObject: setup)).flatMap { String(data: $0, encoding: .utf8) }
        let source = """
            (() => {
                const \(marker) = \(json ?? "null");
                if (!\(marker) || !(\(condition))) return;
                const variables = new CSSStyleSheet();
                const base = new CSSStyleSheet();
                const file = new CSSStyleSheet();
                const isFile = \(marker).file && \(showsFile);
                if (isFile) file.replaceSync(\(marker).file);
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
                zenTheme.apply(\(marker).theme);
                document.addEventListener('DOMContentLoaded', adoptAll, { once: true });
                addEventListener('load', adoptAll, { once: true });
                if (!\(marker).base) return;
                const declaresBase = () => [...document.querySelectorAll('meta[name="zen-theme"]')]
                    .some((meta) => meta.content.split(/\\s+/).includes('base'));
                const adoptBase = () => {
                    if (!declaresBase()) return false;
                    base.replaceSync(\(marker).base);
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
            """
        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world)
    }
}
