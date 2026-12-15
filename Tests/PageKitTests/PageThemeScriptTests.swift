import JavaScriptCore
import Testing
import WebKit
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
@MainActor
struct PageThemeScriptTests {
    private static let document = """
        class CSSStyleSheet { replaceSync(text) { this.text = text; } }
        class MutationObserver {
            constructor(changed) { this.changed = changed; }
            observe() { watching = this; }
            disconnect() { watching = null; }
        }
        let watching = null;
        let metas = [];
        const listeners = {};
        const addEventListener = (name, run) => { listeners[name] = run; };
        const location = { pathname: '/notes.md' };
        const document = {
            adoptedStyleSheets: [], contentType: 'text/html', body: null, addEventListener,
            querySelectorAll: () => metas,
        };
        const adopted = () => document.adoptedStyleSheets.map((sheet) => sheet.text).join('|');
        """

    private let context = JSContext()!

    private func start(base: String? = "BASE", when condition: String = "true", before setup: String = "") {
        run(Self.document)
        run(setup)
        run(PageThemeScript.userScript(theme: ["--zen-a": "1"], base: base, when: condition).source)
    }

    @discardableResult
    private func run(_ script: String) -> String? {
        let value = context.evaluateScript(script)?.toString()
        #expect(context.exception == nil, "\(context.exception?.toString() ?? "")")
        return value
    }

    private var adopted: String? { run("adopted()") }

    @Test func thePageTakesTheVariables_andANewThemeReplacesThem() {
        start()
        #expect(adopted == ":root { --zen-a: 1; }")

        run("{ const values = { '--zen-a': '2' }; \(PageThemeScript.applies) }")

        #expect(adopted == ":root { --zen-a: 2; }")
    }

    @Test func aPageTakesTheBaseOnceItsHeadDeclaresIt() {
        start()
        run("metas = [{ content: 'base' }]; watching.changed();")

        #expect(adopted == ":root { --zen-a: 1; }|BASE")
        #expect(run("watching === null") == "true", "the script still watches the page")
    }

    @Test func aPageWhoseHeadDeclaresNoBaseTakesNone_andIsNoLongerWatched() {
        start()
        run("metas = [{ content: 'other' }]; document.body = {}; watching.changed();")

        #expect(adopted == ":root { --zen-a: 1; }")
        #expect(run("watching === null") == "true", "the script still watches the page")
    }

    @Test(arguments: ["listeners.DOMContentLoaded()", "listeners.load()", "zenTheme.apply({ '--zen-a': '1' })"])
    func aPageThatReplacesItsAdoptedSheetsTakesTheThemeBack(_ event: String) {
        start(before: "metas = [{ content: 'base' }];")
        run("document.adoptedStyleSheets = [];")

        run(event)

        #expect(adopted == ":root { --zen-a: 1; }|BASE")
    }

    @Test func aMarkdownPathTakesTheThemeOnlyWhenItHoldsText() {
        start(when: PageMarkdown.rendersDocument)
        #expect(adopted == "")

        run("document.contentType = 'text/plain';")
        run(PageThemeScript.userScript(theme: ["--zen-a": "1"], base: nil, when: PageMarkdown.rendersDocument).source)

        #expect(adopted == ":root { --zen-a: 1; }")
    }

    @Test func aDocumentWithNoThemeIgnoresANewOne() {
        run(Self.document)
        run("{ const values = { '--zen-a': '2' }; \(PageThemeScript.applies) }")

        #expect(adopted == "")
    }
}
