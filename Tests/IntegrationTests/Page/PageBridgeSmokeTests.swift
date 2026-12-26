import ControlProtocol
import Foundation
import PageKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
@MainActor
struct PageBridgeSmokeTests {
    private final class MessageDelegate: PageSurfaceDelegate {
        var received: [String] = []
        var replyError: String?

        func pageDidChange(_ page: PageSurface) {}
        func page(_ page: PageSurface, open url: URL, in destination: PageLinkDestination) {}
        func pageCanOpenBeside(_ page: PageSurface) -> Bool { false }
        func pageWantsFocus(_ page: PageSurface) {}
        func page(_ page: PageSurface, ended download: PageDownloads.Item) {}
        func page(
            _ page: PageSurface, confirmDownload name: String, from site: String, answer: @escaping (Bool) -> Void
        ) {
            answer(false)
        }
        func pageDidFinishLoad(_ page: PageSurface) {}
        func page(_ page: PageSurface, didSendMessage json: String) async -> String? {
            received.append(json)
            return replyError
        }
    }

    @Test func loopbackMainFrameSendsWhileSubframeAndFilePagesCannot() async throws {
        let site = try await LoopbackSite([
            "/index.html": .init(
                status: 200,
                html: #"<iframe id="sub" src="/sub.html"></iframe><p>ready</p>"#),
            "/sub.html": .init(status: 200, html: #"<p>sub</p>"#),
        ])
        defer { site.stop() }

        let delegate = MessageDelegate()
        let page = PageSurface()
        page.delegate = delegate
        defer { page.end() }

        page.load(site.url("/index.html"))
        #expect(await page.settled(within: 5).error == nil)
        #expect(try await page.evaluate("return typeof window.zen?.send", within: 2) == #""function""#)

        async let waited = page.messages.wait(within: 5)
        while !page.messages.hasWaiters { await Task.yield() }
        let waitedSend = try await page.evaluate(
            #"await window.zen.send({ choice: 'left' }); return 'ok'"#, within: 2)
        #expect(waitedSend == #""ok""#)
        #expect(await waited == .message(.object(["choice": .string("left")])))
        #expect(delegate.received.isEmpty)

        delegate.replyError = nil
        let unwaitedSend = try await page.evaluate(
            #"await window.zen.send({ choice: 'right' }); return 'ok'"#, within: 2)
        #expect(unwaitedSend == #""ok""#)
        #expect(delegate.received == [#"{"choice":"right"}"#])

        delegate.replyError = "The parent pane is closed."
        let rejected = try await page.evaluate(
            #"try { await window.zen.send({ ok: true }); return 'resolved'; } catch (e) { return e.message; }"#,
            within: 2)
        #expect(rejected == #""The parent pane is closed.""#)

        let badInputs = try await page.evaluate(
            """
            const check = async (fn) => { try { await fn(); return false; } catch { return true; } };
            return [
                await check(() => window.zen.send(undefined)),
                await check(() => window.zen.send('a'.repeat(16385))),
                await check(() => window.zen.send({ text: '</zen>' })),
            ];
            """,
            within: 2)
        #expect(badInputs == "[true,true,true]")

        let subframeCheck = try await page.evaluate(
            """
            const win = document.getElementById('sub').contentWindow;
            let posted = false;
            try {
                await win.webkit.messageHandlers.zenBridge.postMessage('{"from":"sub"}');
                posted = true;
            } catch {}
            return [typeof win.zen, posted];
            """,
            within: 2)
        #expect(subframeCheck == #"["undefined",false]"#)

        let fixture = try await PageFixture("<p>local file</p>")
        defer { fixture.end() }
        let fileCheck = try await fixture.page.evaluate(
            """
            let posted = false;
            try {
                await window.webkit.messageHandlers.zenBridge.postMessage('{"from":"file"}');
                posted = true;
            } catch {}
            return [typeof window.zen, posted];
            """,
            within: 2)
        #expect(fileCheck == #"["undefined",false]"#)
    }
}
