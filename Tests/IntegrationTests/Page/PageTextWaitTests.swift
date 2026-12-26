import Foundation
import Testing
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
@MainActor
struct PageTextWaitTests {
    private func pageState(_ page: PageSurface) -> String {
        "hasWebView=\(page.hasWebView) isNavigating=\(page.isNavigating) isLoading=\(page.isLoading)"
            + " url=\(String(describing: page.url)) failure=\(String(describing: page.failure))"
    }

    @Test func waitingForTextStartsADeferredLoad() async throws {
        let fixture = try PageFixture(deferred: "<p>Ready</p>")
        defer { fixture.end() }
        #expect(!fixture.page.hasWebView)
        #expect(await fixture.page.waitForText("Ready", within: 5), "\(pageState(fixture.page))")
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
        #expect(await fixture.page.waitForText("Ready", within: 5), "\(pageState(fixture.page))")
        #expect(probed)
    }
}
