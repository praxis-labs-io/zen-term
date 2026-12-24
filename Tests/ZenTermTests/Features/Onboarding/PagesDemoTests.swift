import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked)
struct PagesDemoTests {
    @Test(ReducedMotion(enabled: false)) func tourWaitsForBothPaintAndReplyAndCyclesSettledPages() {
        let clock = ManualClock()
        var selections: [Int] = []
        let tour = PagesTour(clock: clock) { selections.append($0) }
        for index in 0..<8 {
            let page = index % 4
            var session = PagesDemo.examples[page].session
            if index >= 4 { session.finish() }
            tour.showing(page, session: session)
            if index < 4 {
                tour.progress(session, revealed: true)
                clock.advance(by: 30)
                session.finish()
                tour.progress(session, revealed: false)
                clock.advance(by: 30)
                #expect(selections.count == index)
            }
            tour.progress(session, revealed: true)
            clock.advance(by: (index < 4 ? Motion.Sample.readingBeat : Motion.Sample.interval) - 0.01)
            #expect(selections.count == index)
            clock.advance(by: 0.02)
            #expect(selections.count == index + 1)
        }
        #expect(selections == [1, 2, 3, 0, 1, 2, 3, 0])
        tour.moves.cancel()
        #expect(!clock.hasPendingWork)
    }

    @Test(ReducedMotion(enabled: false)) func aHeldPageGetsAFullIntervalAndTeardownIsFinal() {
        let clock = ManualClock()
        var selections: [Int] = []
        let tour = PagesTour(clock: clock) { selections.append($0) }
        var session = PagesDemo.examples[2].session
        tour.showing(2, session: session)
        session.finish()
        tour.moves.hold(.press, true)
        tour.progress(session, revealed: true)
        tour.moves.hold(.focus, true)
        tour.moves.hold(.press, false)
        clock.advance(by: 30)
        tour.moves.hold(.focus, false)
        clock.advance(by: Motion.Sample.interval - 0.01)
        #expect(selections.isEmpty)
        clock.advance(by: 0.02)
        #expect(selections == [3])
        tour.moves.cancel()
        tour.showing(0, session: session)
        tour.progress(session, revealed: true)
        clock.advance(by: 30)
        #expect(selections == [3])
    }

    @Test(ReducedMotion(enabled: false)) func aSettledSessionGetsAFullIntervalAfterRemountPaint() {
        let clock = ManualClock()
        var selections: [Int] = []
        let tour = PagesTour(clock: clock) { selections.append($0) }
        var session = PagesDemo.examples[1].session
        session.finish()
        tour.showing(1, session: session)
        tour.progress(session, revealed: false)
        clock.advance(by: 30)
        tour.progress(session, revealed: true)
        clock.advance(by: Motion.Sample.interval - 0.01)
        #expect(selections.isEmpty)
        clock.advance(by: 0.02)
        #expect(selections == [2])
        tour.moves.cancel()
    }

    @Test(ReducedMotion(enabled: false)) func pageInputDefersTheMoveEvenWhenTheReplyArrivesAfterIdle() {
        let clock = ManualClock()
        var selections: [Int] = []
        let tour = PagesTour(clock: clock) { selections.append($0) }
        var session = PagesDemo.examples[0].session
        tour.showing(0, session: session)
        tour.moves.interact()
        clock.advance(by: Motion.Sample.readingBeat + 0.1)
        session.finish()
        tour.progress(session, revealed: true)
        clock.advance(by: Motion.Sample.interval - 0.11)
        #expect(selections.isEmpty)
        clock.advance(by: 0.02)
        #expect(selections == [1])
        tour.moves.cancel()
    }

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

    @Test func eachDrawerOpensAfterItsCommandAndBeforeTheReply() {
        for example in PagesDemo.examples {
            var session = example.session
            #expect(!session.isExpanded)
            while !session.expandsNext, session.nextDelay != nil { session.advance() }
            #expect(session.expandsNext)
            session.advance()
            #expect(session.isExpanded)
            #expect(session.nextDelay != nil)
        }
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

    @Test func everyPageShipsWithItsResourcesAndOnlyTheGuideUsesMarkdown() async throws {
        for example in PagesDemo.examples {
            let contents = await SamplePageResult.read(example.file)
            let (data, renderer) = try #require(contents)
            #expect(!data.isEmpty)
            if example.title == "Dev App" || example.title == "Design" {
                let mode = example.title == "Dev App" ? "app" : "design"
                let html = String(decoding: data, as: UTF8.self)
                #expect(html.contains("<body class=\"\(mode)\">"))
                #expect(html.components(separatedBy: "font/ttf;base64,").count == 3)
                #expect(!html.contains("{{MODE}}"))
            }
            #expect((renderer != nil) == (example.title == "Markdown"))
        }
    }
}
