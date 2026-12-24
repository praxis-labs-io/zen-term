#if DEBUG
    import Testing
    import ZenTermTestSupport

    @testable import ZenTerm

    @Suite(.leakChecked)
    struct PagesDemoTests {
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
#endif
