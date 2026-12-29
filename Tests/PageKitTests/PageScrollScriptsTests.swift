import JavaScriptCore
import Testing
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
@MainActor
struct PageScrollScriptsTests {
    private static let document = """
        class AbortController { abort() { listeners = {}; } }
        class MutationObserver {
            constructor(changed) { this.changed = changed; }
            observe() { watching = this; }
            disconnect() { watching = null; }
        }
        class Element {
            constructor(tag, { id = '', kind = null, text = '', most = 0, overflow = 'auto' } = {}, children = []) {
                Object.assign(this, { localName: tag, id, kind, text, most, children, overflow });
                Object.assign(this, { scrollLeft: 0, scrollTop: 0, clientWidth: 0, scrollWidth: 0, clientHeight: 0 });
                for (const child of children) child.parentElement = this;
            }
            get isConnected() { return this === root || !!this.parentElement?.isConnected; }
            get scrollHeight() { return this.most; }
            getAttribute() { return this.kind; }
            scrollTo({ top }) { this.scrollTop = Math.min(top, this.most); }
            add(child) { this.children.push(child); child.parentElement = this; }
        }
        Object.defineProperty(globalThis, 'scrollX', { get: () => root.scrollLeft });
        Object.defineProperty(globalThis, 'scrollY', { get: () => root.scrollTop });
        let listeners = {}, watching = null, tick = null, now = 0, root;
        const within = (node) => [node, ...node.children.flatMap(within)];
        const NodeFilter = {}, CSS = { escape: (id) => id };
        const history = { scrollRestoration: 'auto' }, location = { hash: '' }, performance = { now: () => now };
        const getComputedStyle = ({ overflow }) => ({ overflowX: overflow, overflowY: overflow });
        const setInterval = (run) => { tick = run; return 1; };
        const clearInterval = () => { tick = null; };
        const addEventListener = (name, run) => { listeners[name] = run; };
        const document = {
            readyState: 'interactive', addEventListener,
            get documentElement() { return root; }, get scrollingElement() { return root; },
            get body() { return root.children[0]; },
            querySelectorAll: (query) => within(root).filter(({ id }) => query === '*' || query === `[id="${id}"]`),
            createTreeWalker: (node) => {
                const texts = within(node).map((each) => ({ data: each.text }));
                return { nextNode() { return this.currentNode = texts.shift(); } };
            },
        };
        const load = (most, ...children) => {
            root = new Element('html', { most }, [new Element('body', {}, children)]);
            listeners = {}; watching = null; tick = null;
            delete globalThis.zenReloadScroll; delete globalThis.zenElementCapture;
        };
        const el = (tag, options, ...children) => new Element(tag, options, children);
        const wait = (time) => { now += time; tick?.(); };
        const find = (text) => within(root).find((node) => node.text === text);
        const settle = () => globalThis.zenReloadScroll?.settle();
        """

    private let context = JSContext()!

    init() { run(Self.document) }

    @discardableResult
    private func run(_ script: String) -> String? {
        let value = context.evaluateScript(script)?.toString()
        #expect(context.exception == nil, "\(context.exception?.toString() ?? "")")
        return value
    }

    private func reload(from before: String, scrolled: String, to after: String, at start: String = "") {
        run("load(\(before)); \(scrolled)")
        reload(to: after, at: start)
    }

    private func reload(to after: String, at start: String = "") {
        run("var saved = (() => { \(PageScrollScripts.reads) })(); load(\(after)); \(start)")
        run("((saved) => { \(PageScrollScripts.restores) })(saved);")
    }

    private var pageOffset: String? { run("root.scrollTop") }

    private func offset(_ text: String) -> String? { run("find('\(text)').scrollTop") }

    @Test func thePageAndEachPanelComeBack_andOneThatIsGoneIsSkipped() {
        let panels = """
            el('main', { id: 'm', text: 'main', most: 900 }),
            el('aside', { kind: 'side', text: 'side', most: 900 })
            """
        let gone = "el('nav', { id: 'gone', text: 'nav', most: 900 })"
        reload(
            from: "4000, \(gone), \(panels)",
            scrolled: """
                root.scrollTop = 1500; find('main').scrollTop = 300; find('side').scrollTop = 200;
                find('nav').scrollTop = 100;
                """,
            to: "4000, \(panels)")

        #expect(pageOffset == "1500")
        #expect(offset("main") == "300")
        #expect(offset("side") == "200")
    }

    @Test func likePanelsAreMatchedByTheirText_neverByTheirOrder() {
        func columns(_ names: String...) -> String {
            names.map { "el('div', { kind: 'column', text: '\($0)', most: 900 })" }.joined(separator: ", ")
        }
        reload(
            from: "0, \(columns("todo", "doing", "done", "same", "same"))",
            scrolled: "find('doing').scrollTop = 200; find('todo').scrollTop = 100; find('same').scrollTop = 50;",
            to: "0, \(columns("doing", "done", "new", "same"))")

        #expect(offset("doing") == "200")
        #expect(offset("done") == "0")
        #expect(offset("new") == "0")
        #expect(offset("same") == "0", "two panels with the same text were told apart")
    }

    @Test func anIDOnAnotherKindOfElement_orOnTwo_isNoMatch() {
        for after in [
            "el('ul', { id: 'm', text: 'a', most: 900 })",
            "el('div', { id: 'm', text: 'a', most: 900 }), el('div', { id: 'm', text: 'b', most: 900 })",
        ] {
            reload(
                from: "0, el('div', { id: 'm', text: 'a', most: 900 })", scrolled: "find('a').scrollTop = 200;",
                to: "0, \(after)")
            #expect(offset("a") == "0")
        }
    }

    @Test func aPageThatFillsInLateReachesItsPlace_andStaysAtTheNearestUntilThen() {
        reload(from: "4000", scrolled: "root.scrollTop = 1500;", to: "0")
        run("listeners.load(); settle();")
        #expect(pageOffset == "0")

        run("root.most = 700; wait(600);")
        #expect(pageOffset == "700")
        run("root.most = 4000; now += 50; watching.changed();")
        #expect(pageOffset == "1500")

        run("root.most = 0; root.scrollTop = 0; wait(100); root.most = 4000; wait(100);")
        #expect(pageOffset == "1500", "a page that emptied and filled again lost its place")
    }

    @Test func theWatchEndsFiveSecondsAfterTheLoad() {
        reload(from: "4000", scrolled: "root.scrollTop = 1500;", to: "0")
        run("wait(6000); listeners.load(); settle(); wait(4900); root.most = 700; wait(50);")
        #expect(pageOffset == "700")

        run("wait(100); root.most = 4000; wait(100);")
        #expect(pageOffset == "700")
        #expect(run("tick === null && watching === null && !globalThis.zenReloadScroll") == "true")
    }

    @Test(arguments: ["wheel", "touchstart", "pointerdown", "keydown"])
    func thePersonEndsTheRestore(_ event: String) {
        reload(from: "4000", scrolled: "root.scrollTop = 1500;", to: "700")
        run("listeners.\(event)({ isTrusted: false }); root.most = 800; wait(100);")
        #expect(pageOffset == "800", "a page's own event ended the restore")

        run("listeners.\(event)({ isTrusted: true }); root.most = 4000; wait(100); listeners.load?.(); settle();")
        #expect(pageOffset == "800")
    }

    @Test func aPlaceThePageSetsAfterItsLoadIsKept_whileItsPanelsStillComeBack() {
        let panel = "el('main', { id: 'm', text: 'main', most: 900 })"
        reload(
            from: "4000, \(panel)", scrolled: "root.scrollTop = 1500; find('main').scrollTop = 300;", to: "4000")
        run("listeners.load(); settle(); root.scrollTop = 40; document.body.add(\(panel)); wait(100);")

        #expect(pageOffset == "40")
        #expect(offset("main") == "300")
    }

    @Test func aMoveWhileTheLoadEndsIsWebKits_unlessThePageTookOverRestoration() {
        for (restoration, expected) in [("auto", "1500"), ("manual", "40")] {
            run("history.scrollRestoration = '\(restoration)';")
            reload(from: "4000", scrolled: "root.scrollTop = 1500;", to: "4000")
            run("listeners.load(); root.scrollTop = 40; settle();")
            #expect(pageOffset == expected, "\(restoration)")
        }
    }

    @Test func aPlaceWebKitGaveBeforeTheRestoreStarts_isUndone_unlessThePageTookOverRestoration() {
        for (restoration, expected) in [("auto", "1500"), ("manual", "40")] {
            run("history.scrollRestoration = '\(restoration)'; document.readyState = 'complete';")
            reload(from: "4000", scrolled: "root.scrollTop = 1500;", to: "4000", at: "root.scrollTop = 40;")
            #expect(pageOffset == expected, "\(restoration)")
        }
    }

    @Test func aReloadDuringAnElementCaptureKeepsThePersonsOffsets() {
        let panel = "el('main', { id: 'm', text: 'main', most: 900 })"
        reload(
            from: "4000, \(panel)",
            scrolled: """
                root.scrollTop = 2000; find('main').scrollTop = 800;
                globalThis.zenElementCapture = { offset: [0, 1500], before: [[find('main'), 0, 300]] };
                """,
            to: "4000, \(panel)")

        #expect(pageOffset == "1500")
        #expect(offset("main") == "300")
    }

    @Test func anElementCaptureDuringARestoreIsLeftAlone() {
        reload(from: "4000", scrolled: "root.scrollTop = 1500;", to: "700")
        run("globalThis.zenElementCapture = {}; root.scrollTop = 20; root.most = 4000; wait(100);")
        #expect(pageOffset == "20")

        run("root.scrollTop = 700; delete globalThis.zenElementCapture; wait(100);")
        #expect(pageOffset == "1500")
    }

    @Test func aSecondReloadBeforeThePageFillsInKeepsThePlacesStillOwed() {
        let panel = "el('main', { id: 'm', text: 'main', most: 900 })"
        reload(
            from: "4000, \(panel)", scrolled: "root.scrollTop = 1500; find('main').scrollTop = 300;", to: "0")
        reload(to: "4000, \(panel)")

        #expect(pageOffset == "1500")
        #expect(offset("main") == "300")
    }
}
