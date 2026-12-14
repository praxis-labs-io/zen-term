import Foundation
import Testing
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
@MainActor
struct PageTextWaitTests {
    @Test func waitingForTextStartsADeferredLoad() async throws {
        let fixture = try await PageFixture("<p>Ready</p>")
        defer { fixture.end() }
        let page = PageSurface()
        defer { page.end() }
        page.load(fixture.folder.appending(path: "index.html"))

        #expect(await page.waitForText("Ready", within: 2))
    }

    @Test func textThePageAddsAfterTheWaitBeganAnswers() async throws {
        let fixture = try await PageFixture(
            """
            <p>Loading</p>
            <script>
            history.pushState({}, '', '#step');
            addEventListener('popstate', () => document.body.append('Ready'));
            </script>
            """)
        defer { fixture.end() }
        var probed = false
        fixture.page.pauseBetweenTextProbes = { [weak page = fixture.page] _ in
            guard let page else { return }
            probed = true
            page.goBack()
            await waitUntil("the page to append Ready") { try await page.text(within: 1).contains("Ready") }
        }
        #expect(await fixture.page.waitForText("Ready", within: 5))
        #expect(probed)
    }
}
