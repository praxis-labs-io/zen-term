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

    @Test func textAlreadyShowingAnswersAtOnce() async throws {
        let fixture = try await PageFixture("<p>Ready</p>")
        defer { fixture.end() }
        #expect(await fixture.page.waitForText("Ready", within: 5))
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

    @Test func textOnThePageALoadBringsAnswers() async throws {
        let fixture = try await PageFixture("<p>First</p>", files: ["next.html": "<p>Ready</p>"])
        defer { fixture.end() }
        let next = fixture.folder.appending(path: "next.html")
        var probed = false
        fixture.page.pauseBetweenTextProbes = { [weak page = fixture.page] _ in
            guard let page else { return }
            probed = true
            page.load(next)
            #expect(await page.settled(within: 1).error == nil)
        }
        #expect(await fixture.page.waitForText("Ready", within: 5))
        #expect(probed)
    }

    @Test func textInAHiddenBodyWaitsForTheBodyToShow() async throws {
        let fixture = try await PageFixture("<body style='display: none'>Ready</body>")
        defer { fixture.end() }
        var probed = false
        fixture.page.pauseBetweenTextProbes = { [weak page = fixture.page] _ in
            guard let page else { return }
            probed = true
            _ = try await page.evaluate("document.body.style.display = 'block'", within: 1)
        }

        #expect(await fixture.page.waitForText("Ready", within: 5))
        #expect(probed)
    }

    @Test func textThatNeverShowsAnswersFalseAtTheDeadline() async throws {
        let fixture = try await PageFixture("<p>Loading</p>")
        defer { fixture.end() }
        #expect(await fixture.page.waitForText("Ready", within: 0) == false)
    }
}
