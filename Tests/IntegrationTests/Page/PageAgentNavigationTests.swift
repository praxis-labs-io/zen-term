import PageKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
@MainActor
struct PageAgentNavigationTests {
    @Test func anAgentsBackKeepsTheAddressWebKitGoesTo_asSoonAsItStarts() async throws {
        let pushing = "<script>onload = () => setTimeout(() => history.pushState(null, '', '#skipped'), 0)</script>"
        let fixture = try await PageFixture(
            "<p>one</p>", files: ["two.html": pushing])
        defer { fixture.end() }
        let page = fixture.page
        page.load(fixture.folder.appending(path: "two.html"))
        try #require(await page.settled(within: 5).error == nil)
        await waitUntil("the page to push an entry") { page.url?.fragment() == "skipped" }

        try #require(page.goBackForAgent())
        let kept = try #require(page.agentNavigation?.url)
        try #require(await page.settled(within: 5).error == nil)

        #expect(page.savedAddress == kept)
        #expect(kept.lastPathComponent == "index.html", "WebKit skipped no entry")
    }
}
