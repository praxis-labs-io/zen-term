import Foundation
import PageKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
@MainActor
struct PageEvalTests {
    private func evaluate(_ script: String, within seconds: Double = 5) async throws -> String {
        let fixture = try await PageFixture("<script>var answer = 7;</script><p>Hi</p>")
        defer { fixture.end() }
        return try await fixture.page.evaluate(script, within: seconds)
    }

    private func failure(_ script: String, within seconds: Double = 5) async throws -> PageScriptError? {
        do {
            _ = try await evaluate(script, within: seconds)
            return nil
        } catch let error as PageScriptError {
            return error
        }
    }

    @Test func returnsEachKindOfValueAsJSON() async throws {
        #expect(try await evaluate("return 1 + 1") == "2")
        #expect(try await evaluate("return 'hi'") == #""hi""#)
        #expect(try await evaluate("return { a: [1, null, true] }") == #"{"a":[1,null,true]}"#)
        #expect(try await evaluate("return await new Promise((done) => queueMicrotask(() => done(3)))") == "3")
    }

    @Test func aScriptThatReturnsNothingAnswersNull() async throws {
        #expect(try await evaluate("document.title = 'x'") == "null")
    }

    @Test func runsInThePagesOwnWorld() async throws {
        #expect(try await evaluate("return answer") == "7")
    }

    @Test func aThrownErrorGivesItsMessage() async throws {
        #expect(try await failure("throw new Error('bad')") == .threw("Error: bad"))
    }

    @Test func aValueJSONCannotEncodeSaysSo() async throws {
        #expect(try await failure("return () => 1") == .unencodable("it is a function."))
        #expect(
            try await failure("const a = {}; a.self = a; return a")
                == .unencodable("JSON.stringify cannot serialize cyclic structures."))
    }

    @Test func closingAPageReleasesItWhileItsScriptIsStillPending() async throws {
        var fixture: PageFixture? = try await PageFixture("<p>Hi</p>")
        weak var released: PageSurface?
        released = fixture?.page
        let eval = Task { [page = try #require(fixture?.page)] in
            try await page.evaluate(
                """
                console.warn('script started');
                return await (window.pendingEval = new Promise(() => {}));
                """, within: 5)
        }
        await waitUntil("the script to start") { fixture?.page.console.entries.count == 1 }
        fixture?.end()
        fixture = nil

        await #expect(throws: PageScriptError.replaced) { try await eval.value }
        await waitUntil("the page to release") { released == nil }
    }

    @Test func aScriptThatNeverFinishesTimesOut_andThePageStillAnswers() async throws {
        let fixture = try await PageFixture("<p>Hi</p>")
        defer { fixture.end() }
        await #expect(throws: PageScriptError.timedOut(0)) {
            try await fixture.page.evaluate("return new Promise(() => {})", within: 0)
        }
        #expect(try await fixture.page.text(within: 5) == "Hi")
    }
}
