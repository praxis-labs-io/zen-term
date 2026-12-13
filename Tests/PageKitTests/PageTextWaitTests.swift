import Foundation
import PageKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
@MainActor
struct PageTextWaitTests {
    // The wait sends its script from a task of its own, so a few turns of the main actor let it reach the page first.
    private func scriptsStarted() async {
        for _ in 0..<10 { await Task.yield() }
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
        async let shown = fixture.page.waitForText("Ready", within: 5)
        await scriptsStarted()
        fixture.page.goBack()
        #expect(await shown)
    }

    @Test func textOnThePageALoadBringsAnswers() async throws {
        let fixture = try await PageFixture("<p>First</p>", files: ["next.html": "<p>Ready</p>"])
        defer { fixture.end() }
        async let shown = fixture.page.waitForText("Ready", within: 5)
        await scriptsStarted()
        fixture.page.load(fixture.folder.appending(path: "next.html"))
        #expect(await shown)
    }

    @Test func textThatNeverShowsAnswersFalseAtTheDeadline() async throws {
        let fixture = try await PageFixture("<p>Loading</p>")
        defer { fixture.end() }
        #expect(await fixture.page.waitForText("Ready", within: 0) == false)
    }
}
