import WebKit

// Sets the theme's `--zen-*` variables on a page's root, and the base stylesheet once the page declares
// `<meta name="zen-theme" content="base">`, from a content world of its own. Adopted sheets leave the page's DOM
// as the page wrote it.
enum PageThemeScript {
    static let world = WKContentWorld.world(name: "theme")

    static let marker = "zenThemeSetup"

    static let applies = "if (globalThis.zenTheme) zenTheme.apply(values);"

    static func userScript(theme: [String: String], base: String?) -> WKUserScript {
        let setup: [String: Any] = ["theme": theme, "base": base ?? ""]
        let json = (try? JSONSerialization.data(withJSONObject: setup)).flatMap { String(data: $0, encoding: .utf8) }
        let source = """
            (() => {
                const \(marker) = \(json ?? "null");
                if (!\(marker)) return;
                const variables = new CSSStyleSheet();
                const base = new CSSStyleSheet();
                const adopt = (sheet) => {
                    if (!document.adoptedStyleSheets.includes(sheet))
                        document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
                };
                globalThis.zenTheme = {
                    apply(values) {
                        const declarations = Object.entries(values).map(([name, value]) => `${name}: ${value};`);
                        variables.replaceSync(`:root { ${declarations.join(' ')} }`);
                    },
                };
                zenTheme.apply(\(marker).theme);
                adopt(variables);
                if (!\(marker).base) return;
                const wantsBase = () => [...document.querySelectorAll('meta[name="zen-theme"]')]
                    .some((meta) => meta.content.split(/\\s+/).includes('base'));
                const adoptBase = () => {
                    if (!wantsBase()) return false;
                    base.replaceSync(\(marker).base);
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
