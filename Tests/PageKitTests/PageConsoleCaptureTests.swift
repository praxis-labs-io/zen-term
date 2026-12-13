import Foundation
import PageKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
@MainActor
struct PageConsoleCaptureTests {
    // A page loaded from a file is its own opaque origin, so WebKit hides a thrown error's message and source.
    private static let page = """
        <script>
        console.log('quiet');
        console.error('broke', { code: 7 });
        console.warn('careful');
        Promise.reject(new Error('nobody caught'));
        </script>
        <script>throw new Error('thrown');</script>
        <img src="missing.png">
        """

    @Test func forwardsErrorsWarningsExceptionsAndFailedLoads_andNotLogs() async throws {
        let fixture = try await PageFixture(Self.page)
        defer { fixture.end() }
        let page = fixture.page
        await waitUntil("five entries") { page.console.entries.count >= 5 }

        let entries = page.console.entries
        #expect(entries.contains { $0.kind == .error && $0.text == #"broke {"code":7}"# })
        #expect(entries.contains { $0.kind == .warning && $0.text == "careful" })
        #expect(entries.contains { $0.kind == .exception && $0.text == "Script error." }, "\(entries)")
        #expect(entries.contains { $0.kind == .exception && $0.text.contains("nobody caught") })
        #expect(entries.contains { $0.kind == .load && $0.source?.hasSuffix("/missing.png") == true })
        #expect(!entries.contains { $0.text.contains("quiet") })
    }

    @Test func anUnprintableValueLeavesThePagesConsoleWorking() async throws {
        let fixture = try await PageFixture("<p>Waiting</p>")
        defer { fixture.end() }
        let result = try await fixture.page.evaluate(
            """
            const unprintable = Object.create(null);
            unprintable.self = unprintable;
            console.error(unprintable);
            return 'continued';
            """, within: 5)
        #expect(result == #""continued""#)
    }

    @Test func aReloadKeepsTheEntriesBeforeIt() async throws {
        let fixture = try await PageFixture("<script>console.error('once')</script>")
        defer { fixture.end() }
        let page = fixture.page
        await waitUntil("the first entry") { page.console.entries.count == 1 }
        page.reload()
        await waitUntil("the entry after the reload") { page.console.entries.count == 2 }
        #expect(page.console.entries.map(\.seq) == [1, 2])
    }

    @Test func anEndedPageIsFreed() async throws {
        weak var freed: PageSurface?
        do {
            let fixture = try await PageFixture("<p>Hi</p>")
            freed = fixture.page
            fixture.end()
        }
        await waitUntil("the page to be freed") { freed == nil }
    }
}
