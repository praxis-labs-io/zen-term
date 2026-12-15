import PageKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
struct PageConsoleTests {
    @Test func theEntryPastTheCapDropsTheOldest() {
        var console = PageConsole()
        for n in 1...PageConsole.capacity { console.append(.error, "\(n)") }
        #expect(console.entries.count == 200)
        console.append(.warning, "201")
        #expect(console.entries.count == 200)
        #expect(console.entries.first?.text == "2")
        #expect(console.entries.last?.seq == 201)
    }

    @Test func aLongEntryIsCut() {
        var console = PageConsole()
        console.append(.error, String(repeating: "a", count: 5000), source: String(repeating: "b", count: 5000))
        #expect(console.entries.first?.text.count == 2000)
        #expect(console.entries.first?.source?.count == 2000)
    }

    @Test func afterAnswersOnlyLaterEntries() {
        var console = PageConsole()
        console.append(.error, "a")
        console.append(.load, "b", source: "http://localhost/x.png")
        console.append(.exception, "c")
        #expect(console.entries(after: 1).map(\.text) == ["b", "c"])
        #expect(console.entries(after: 3).isEmpty)
        #expect(console.entries(after: 0).count == 3)
    }
}
