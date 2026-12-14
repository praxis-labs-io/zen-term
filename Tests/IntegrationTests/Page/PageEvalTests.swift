import Foundation
import PageKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
@MainActor
struct PageEvalTests {
    @Test func evaluatesInThePagesWorldAndReturnsJSON() async throws {
        let fixture = try await PageFixture("<script>var answer = 7;</script><p>Hi</p>")
        defer { fixture.end() }
        let page = fixture.page

        #expect(try await page.evaluate("return answer + 1", within: 5) == "8")
        #expect(try await page.evaluate("return 'hi'", within: 5) == #""hi""#)
        #expect(
            try await page.evaluate("return { a: [answer, null, true] }", within: 5) == #"{"a":[7,null,true]}"#)
        #expect(
            try await page.evaluate("return await new Promise((done) => queueMicrotask(() => done(3)))", within: 5)
                == "3")
        #expect(try await page.evaluate("document.title = 'x'", within: 5) == "null")
        await #expect(throws: PageScriptError.threw("Error: bad")) {
            try await page.evaluate("throw new Error('bad')", within: 5)
        }
        await #expect(throws: PageScriptError.unencodable("it is a function.")) {
            try await page.evaluate("return () => 1", within: 5)
        }
    }

    @Test func aScriptThatNeverFinishesTimesOut_andThePageStillAnswers() async throws {
        var fixture: PageFixture? = try await PageFixture("<p>Hi</p>")
        defer { fixture?.end() }
        weak var released: PageSurface?
        released = fixture?.page
        await #expect(throws: PageScriptError.timedOut(0)) {
            try await #require(fixture?.page).evaluate("return new Promise(() => {})", within: 0)
        }
        #expect(try await #require(fixture?.page).text(within: 5) == "Hi")

        let eval = Task { [page = try #require(fixture?.page)] in
            try await page.evaluate(
                "console.warn('script started'); return await new Promise(() => {});", within: 5)
        }
        await waitUntil("the script to start") { fixture?.page.console.entries.count == 1 }
        fixture?.end()
        fixture = nil
        await #expect(throws: PageScriptError.replaced) { try await eval.value }
        await waitUntil("the closed page to release") { released == nil }
    }
}
