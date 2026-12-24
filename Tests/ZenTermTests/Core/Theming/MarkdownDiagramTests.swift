import JavaScriptCore
import PageKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct MarkdownDiagramTests {
    private static let document = """
        const posts = [];
        const rendered = [];
        const ids = [];
        const configs = [];
        let loads = true;
        let theme = {};
        let viewBox = null;
        let textColor = 'rgb(0, 0, 0)';
        let found = {};
        const library = {
            initialize: (config) => configs.push(config),
            render: async (id, source) => {
                ids.push(id);
                rendered.push(source);
                if (source.includes('broken')) throw new Error('Parse error on line 1');
                return { svg: `<svg>${rendered.length}</svg>` };
            },
        };
        const window = { webkit: { messageHandlers: { zenMarkdown: { postMessage: async (message) => {
            posts.push(message);
            if (message.load && !loads) throw new Error('Mermaid is missing');
            if (message.load) globalThis.mermaid = library;
        } } } } };
        class Element {
            constructor(tag) {
                this.tag = tag;
                this.children = [];
                this.busy = true;
                this.drawing = { viewBox: { baseVal: viewBox }, style: {}, querySelectorAll: (query) => found[query] || [] };
            }
            set innerHTML(html) {
                this.html = html;
                if (this.tag !== 'article') return;
                this.figures = (html.match(/<figure class="diagram"[^]*?<\\/figure>/g) || []).map((figure) => {
                    const made = new Element('figure');
                    made.firstElementChild = { code: figure };
                    return made;
                });
            }
            querySelectorAll() { return this.figures; }
            querySelector() { return this.drawing; }
            replaceChildren(...children) { this.children = children; }
            removeAttribute(name) { if (name === 'aria-busy') this.busy = false; }
            append() {}
        }
        let article = null;
        const location = { href: 'http://127.0.0.1/notes.md#top' };
        const getComputedStyle = () => ({ color: textColor, getPropertyValue: (name) => theme[name] || '' });
        const document = {
            head: new Element('head'), documentElement: {},
            createElement: (tag) => new Element(tag),
            body: { textContent: '', replaceChildren: (shown) => { article = shown; } },
        };
        globalThis.zenMarkdownSetup = { stylesheet: '' };
        """

    private let context = JSContext()!

    @discardableResult
    private func run(_ script: String) -> String? {
        let value = context.evaluateScript(script)?.toString()
        #expect(context.exception == nil, "\(context.exception?.toString() ?? "")")
        return value
    }

    private func render(
        _ markdown: String, theme: [String: String] = PageTheme.variables(), before setup: String = ""
    ) throws {
        let renderer = try #require(MarkdownPage.renderer)
        run(Self.document)
        run(setup)
        try take(theme)
        context.setObject(markdown, forKeyedSubscript: "markdown" as NSString)
        run("document.body.textContent = markdown;")
        run(renderer.parser)
        run("globalThis.Prism = { manual: true, disableWorkerMessageHandler: true };")
        run(renderer.highlighter)
        run(renderer.renderer)
    }

    private func take(_ theme: [String: String]) throws {
        context.setObject(theme, forKeyedSubscript: "given" as NSString)
        run("theme = given;")
    }

    private nonisolated static func block(_ source: String, as language: String = "mermaid") -> String {
        "```\(language)\n\(source)\n```\n"
    }

    @Test(arguments: ["# Notes", block("let a = 1", as: "swift"), block("a", as: "mermaid-js"), "the word mermaid"])
    func aDocumentWithNoMermaidBlockNeverAsksForMermaid(_ markdown: String) throws {
        try render(markdown)

        #expect(run("posts.length") == "0")
        #expect(run("typeof zenMarkdown") == "undefined")
    }

    @Test func blocksAskForMermaidOnce_andEachIsDrawn() throws {
        try render(Self.block("one") + "\n- item\n\n  ```Mermaid title\n  two\n  ```\n")

        #expect(run("JSON.stringify(posts)") == #"[{"load":"mermaid"}]"#)
        #expect(run("JSON.stringify(rendered)") == #"["one\n","two\n"]"#)
        #expect(run("article.figures.map((figure) => figure.html).join()") == "<svg>1</svg>,<svg>2</svg>")
        #expect(run("article.figures.some((figure) => figure.busy)") == "false")
    }

    @Test func theDiagramTakesTheThemeAsOpaqueColors() throws {
        var theme = PageTheme.variables()
        theme["--zen-color-scheme"] = "light"
        theme["--zen-background"] = "#ffffff"
        theme["--zen-fill-rest"] = "rgb(0 0 0 / 0.2)"
        theme["--zen-ink-normal"] = "rgb(10 20 30 / 1)"
        try render(Self.block("one"), theme: theme)

        #expect(run("configs[0].securityLevel") == "strict")
        #expect(run("configs[0].themeVariables.darkMode") == "false")
        #expect(run("configs[0].themeVariables.background") == "#ffffff")
        #expect(run("configs[0].themeVariables.primaryColor") == "#cccccc")
        #expect(run("configs[0].themeVariables.primaryTextColor") == "#0a141e")
    }

    @Test func everyThemeVariableOfTheDiagramIsSet() throws {
        try render(Self.block("one"))

        let unset = """
            Object.entries(configs[0].themeVariables)
                .filter(([, value]) => /NaN|undefined|""/.test(JSON.stringify(value) ?? 'undefined'))
                .map(([name]) => name).join()
            """
        #expect(run(unset) == "")
    }

    @Test func aDiagramOnAPageWithNoThemeDrawsWithMermaidsOwnColorsAndSizes() throws {
        try render(Self.block("one"), theme: [:])

        #expect(run("article.figures[0].html") == "<svg>1</svg>")
        #expect(run("['themeVariables', 'themeCSS', 'fontSize'].filter((name) => name in configs[0]).join()") == "")
    }

    @Test(arguments: [("{ width: 500 }", "400px"), ("null", "undefined")])
    func aDiagramShrinksNoFurtherThanItsLabelsStayLegible(_ viewBox: String, _ width: String) throws {
        try render(Self.block("one"), before: "viewBox = \(viewBox);")

        #expect(run("String(article.figures[0].drawing.style.minWidth)") == width)
    }

    @Test func aPageWithNoThemeAndLightTextTakesMermaidsDarkColors() throws {
        try render(Self.block("one"), theme: [:], before: "textColor = 'rgb(230, 230, 230)';")

        #expect(run("configs[0].theme") == "dark")
    }

    @Test func aLongSequenceKeepsItsLifelinesToTheEnd() throws {
        try render(
            Self.block("one"),
            before: """
                viewBox = { y: -10, width: 500, height: 2828 };
                const ends = [];
                found['.actor-line[y2="2000"]'] = [{ setAttribute: (name, value) => ends.push(name, value) }];
                """)

        #expect(run("ends.join()") == "y2,2818")
    }

    @Test func aNewThemeRedrawsWithoutAskingAgain_andTheSameOneDoesNot() throws {
        var theme = PageTheme.variables()
        try render(Self.block("one"), theme: theme)
        run("zenMarkdown.redraw();")
        #expect(run("rendered.length") == "1")

        theme["--zen-background"] = "#405060"
        try take(theme)
        run("zenMarkdown.redraw();")

        #expect(run("rendered.length") == "2")
        #expect(run("configs.at(-1).themeVariables.background") == "#405060")
        #expect(run("posts.length") == "1")
        #expect(run("ids[0] !== ids[1]") == "true", "Mermaid removes the shown diagram when it draws under its id")
    }

    @Test func aBlockMermaidCannotParseShowsItsSourceAndTheError_andIsReportedOnce() throws {
        var theme = PageTheme.variables()
        try render("# Notes\n\n" + Self.block("broken") + "\n" + Self.block("two"), theme: theme)
        theme["--zen-background"] = "#405060"
        try take(theme)
        run("zenMarkdown.redraw();")

        #expect(run("article.figures[0].children[0].code.includes('broken')") == "true")
        #expect(run("article.figures[0].children[1].textContent") == "Parse error on line 1")
        #expect(run("article.figures[1].html") == "<svg>3</svg>")
        #expect(
            run("JSON.stringify(posts.slice(1))")
                == #"[{"error":"Mermaid: Parse error on line 1","source":"http://127.0.0.1/notes.md:3"}]"#)
    }

    @Test func aBlockOverTheLimitShowsItsSourceInsteadOfMermaidsPlaceholder() throws {
        try render(Self.block(String(repeating: "a", count: 50001)))

        #expect(run("rendered.length") == "0")
        #expect(run("article.figures[0].children[1].textContent") == "The diagram is over 50000 characters.")
        #expect(run("posts.length") == "2")
    }

    @Test func aBlockShowsItsSourceWhenMermaidIsMissing() throws {
        try render(Self.block("one"), before: "loads = false;")

        #expect(run("article.figures[0].children[1].textContent") == "Mermaid is missing")
        #expect(run("article.figures[0].busy") == "false")
    }
}
