import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct PagesDemoTests {
    @Test func tabStepsFromTheNearestRegisteredPaneAroundPageContent() {
        let page = NSView()
        let nested = NSView()
        let content = NSView()
        page.addSubview(nested)
        nested.addSubview(content)
        let stops = [NSView(), page, NSView()]
        let current = ShowcaseWindow.containingStop(of: content, in: stops)
        #expect(KeyboardFocus.step(from: current, delta: 1, count: stops.count, wrap: true) == 2)
        #expect(KeyboardFocus.step(from: current, delta: -1, count: stops.count, wrap: true) == 0)
        #expect(ShowcaseWindow.containingStop(of: content, in: stops + [nested]) == 3)
        #expect(ShowcaseWindow.containingStop(of: content, in: [stops[0], stops[2]]) == nil)
    }

    @Test func switchingResumesEachConversationWithoutReplayingIt() {
        var demo = PagesDemo()
        demo.session.advance()
        let first = demo.session.terminals
        #expect(demo.select(1) == .fromRight)
        demo.session.finish()
        #expect(demo.select(0) == .fromLeft)
        #expect(demo.session.terminals == first)
        #expect(demo.select(1) == .fromRight)
        #expect(demo.session.nextDelay == nil)
        #expect(demo.session.terminals.first?.blocks.last == .reply(PagesDemo.examples[1].response))
    }

    @Test func everyPageShipsWithItsResourcesAndOnlyTheNotesUseMarkdown() async throws {
        for example in PagesDemo.examples {
            let contents = await SamplePageResult.read(example.file)
            let (data, renderer) = try #require(contents)
            #expect(!data.isEmpty)
            #expect((renderer != nil) == (example.title == "Markdown"))
        }
    }
}
