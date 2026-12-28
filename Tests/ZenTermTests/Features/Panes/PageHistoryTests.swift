import AppKit
import Synchronization
import Testing
import ZenTermAppTestSupport
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PageHistoryTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "PageHistoryTests-\(UUID())")
    private var file: URL { folder.appending(path: "page-history.json") }

    private func page(_ address: String, _ title: String = "", on machine: String? = nil) throws -> RecentPage {
        let url = try #require(URL(string: address))
        return try #require(RecentPage(url: url, title: title, machine: machine))
    }

    private func addresses(_ history: PageHistory) -> [String] { history.pages.map(\.address.absoluteString) }

    private func store(_ pages: [RecentPage]) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(pages).write(to: file)
    }

    @Test func visitsFromEveryPaneListNewestFirst_andARepeatMovesToTheTop() throws {
        let history = PageHistory(file: nil)
        let (left, right) = (NSObject(), NSObject())

        history.record(try page("https://a.com/"), shownBy: left)
        history.record(try page("https://b.com/"), shownBy: right)
        history.record(try page("https://c.com/"), shownBy: left)
        history.record(try page("https://a.com/"), shownBy: right)

        #expect(addresses(history) == ["https://a.com/", "https://c.com/", "https://b.com/"])
    }

    @Test func aPageThatStaysShowing_takesItsSettledTitle_andKeepsItsPlace() throws {
        let clock = ManualClock()
        let history = PageHistory(file: nil, clock: clock)
        let (left, right) = (NSObject(), NSObject())
        history.record(try page("https://a.com/", "Loading"), shownBy: left)
        history.record(try page("https://b.com/", "B"), shownBy: right)

        history.record(try page("https://a.com/", "Draft"), shownBy: left)
        history.record(try page("https://a.com/", "Inbox"), shownBy: left)
        #expect(history.pages.map(\.title) == ["B", "Loading"])
        clock.advance(by: PageHistory.titleSettles)

        #expect(history.pages.map(\.title) == ["B", "Inbox"])
    }

    @Test func aTitleSetJustBeforeTheNextPage_staysOffTheOneItLeft() throws {
        let clock = ManualClock()
        let history = PageHistory(file: nil, clock: clock)
        let pane = NSObject()
        history.record(try page("https://a.com/inbox", "Inbox"), shownBy: pane)

        history.record(try page("https://a.com/inbox", "Settings"), shownBy: pane)
        history.record(try page("https://a.com/settings", "Settings"), shownBy: pane)
        clock.advance(by: PageHistory.titleSettles)

        #expect(history.pages.map(\.title) == ["Settings", "Inbox"])
    }

    @Test func aWaitingTitleNeverReplacesAnotherPanesNewerVisit() throws {
        let clock = ManualClock()
        let history = PageHistory(file: nil, clock: clock)
        let (left, right) = (NSObject(), NSObject())
        history.record(try page("https://a.com/", "One"), shownBy: left)

        history.record(try page("https://a.com/", "Two"), shownBy: left)
        history.record(try page("https://a.com/", "Three"), shownBy: right)
        clock.advance(by: PageHistory.titleSettles)

        #expect(history.pages.map(\.title) == ["Three"])
    }

    @Test func clearingReadsTheListAgain_evenWhileNoRowMatches() {
        var reads = 0
        let anchor = NSView()
        let picker = AddressPicker(anchor: anchor, boundsView: anchor)
        picker.source = {
            reads += 1
            return PageAddressList(history: [], openPages: [], recent: [], workspace: nil, machine: nil)
        }
        picker.open()
        picker.type("a")
        #expect(reads == 1)

        PageHistory(file: nil).clear()
        picker.type("ab")

        #expect(reads == 2)
    }

    @Test func aClearTheFileDidNotTakeSaysSo() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data().write(to: folder)
        let history = PageHistory(file: file)

        history.clear()
        await history.finishSaving()

        #expect(!history.isStored)
        #expect(PageHistory.clearedToast(stored: history.isStored).title == "Page History Not Cleared")
    }

    @Test func theOldestPagesPastTheLimitGo() throws {
        let history = PageHistory(file: nil)
        let pane = NSObject()

        for number in 0...PageHistory.limit {
            history.record(try page("https://a.com/\(number)"), shownBy: pane)
        }

        #expect(PageHistory.limit == 200)
        #expect(history.pages.count == 200)
        #expect(addresses(history).first == "https://a.com/200")
        #expect(addresses(history).last == "https://a.com/1")
    }

    @Test func oneAddressOnTwoMachinesIsTwoPages() throws {
        let history = PageHistory(file: nil)
        let pane = NSObject()

        history.record(try page("http://localhost:3000/"), shownBy: pane)
        history.record(try page("http://localhost:3000/", on: "c1"), shownBy: pane)

        #expect(history.pages.map(\.machine) == ["c1", nil])
    }

    @Test func aRelaunchReadsWhatTheLastRunKept() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let served = try #require(URL(string: "http://127.0.0.1:60954/abc/a%20b.html"))
        let report = try #require(
            RecentPage(
                url: served,
                file: URL(fileURLWithPath: "/work/a b.html"), title: "Report", contentType: "text/html", machine: "c1"))
        let first = PageHistory(file: file)
        first.record(report, shownBy: NSObject())
        first.record(try page("https://b.com/", "B"), shownBy: NSObject())
        await first.finishSaving()

        let second = PageHistory(file: file)
        await second.finishSaving()

        #expect(second.pages == first.pages)
        #expect(second.pages.last == report)
    }

    @Test func aPageVisitedWhileTheFileIsRead_joinsTheStoredOnes() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try store([try page("https://old.com/"), try page("https://a.com/")])

        let history = PageHistory(file: file)
        history.record(try page("https://a.com/", "A"), shownBy: NSObject())
        await history.finishSaving()
        let relaunched = PageHistory(file: file)
        await relaunched.finishSaving()

        #expect(addresses(history) == ["https://a.com/", "https://old.com/"])
        #expect(relaunched.pages == history.pages)
    }

    @Test func aMissingOrCorruptFileStartsEmpty_andTheNextVisitIsKept() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let missing = PageHistory(file: file)
        await missing.finishSaving()
        #expect(missing.pages.isEmpty)

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: file)
        let corrupt = PageHistory(file: file)
        corrupt.record(try page("https://a.com/"), shownBy: NSObject())
        await corrupt.finishSaving()
        let relaunched = PageHistory(file: file)
        await relaunched.finishSaving()

        #expect(addresses(relaunched) == ["https://a.com/"])
    }

    @Test(arguments: [true, false])
    func clearing_emptiesTheFileToo(afterReading: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try store([try page("https://a.com/")])
        let history = PageHistory(file: file)
        if afterReading { await history.finishSaving() }

        history.clear()
        await history.finishSaving()
        let relaunched = PageHistory(file: file)
        await relaunched.finishSaving()

        #expect(history.pages.isEmpty)
        #expect(relaunched.pages.isEmpty)
    }

    @Test func aStoredPageWhoseFileIsGone_isNotListed_onceTheHistoryLoads() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try store([
            try page("file:///work/gone.md"), try page("file:///work/kept.md"),
            try page("file:///work/gone.md", on: "c1"), try page("http://localhost:3000/"),
        ])
        let history = PageHistory(file: file) { $0.lastPathComponent == "gone.md" }

        await history.finishSaving()
        await history.checking?.value

        #expect(
            history.listed.map(\.id) == [
                "\nfile:///work/kept.md", "c1\nfile:///work/gone.md", "\nhttp://localhost:3000/",
            ])
    }

    @Test func aFileThatGoesMissing_leavesTheListAtTheNextCheck_andReturnsWhenItIsBack() async throws {
        let gone = Mutex(false)
        let history = PageHistory(file: nil) { _ in gone.withLock { $0 } }
        history.record(try page("file:///work/spec.md"), shownBy: NSObject())

        gone.withLock { $0 = true }
        history.checkFiles()
        await history.checking?.value
        #expect(history.listed.isEmpty)
        #expect(addresses(history) == ["file:///work/spec.md"])

        gone.withLock { $0 = false }
        history.checkFiles()
        await history.checking?.value
        #expect(addresses(history) == history.listed.map(\.address.absoluteString))
    }

    // A check that holds at its first file until released, so a test acts while it runs.
    private nonisolated final class HeldCheck: Sendable {
        private let began = AsyncStream<Void>.makeStream()
        private let gate = DispatchSemaphore(value: 0)
        private let isHeld = Mutex(true)

        func hold() {
            guard isHeld.withLock({ $0 }) else { return }
            began.continuation.yield()
            gate.wait()
        }

        func start() async {
            for await _ in began.stream { return }
        }

        func release() {
            isHeld.withLock { $0 = false }
            gate.signal()
        }
    }

    @Test func aMissingFileShownWhileACheckRuns_staysListed() async throws {
        let check = HeldCheck()
        let history = PageHistory(file: nil) { _ in
            check.hold()
            return true
        }
        let spec = try page("file:///work/spec.md")
        history.record(spec, shownBy: NSObject())
        history.checkFiles()
        await check.start()

        history.record(spec, shownBy: NSObject())
        check.release()
        await history.checking?.value
        #expect(history.listed == [spec])

        history.checkFiles()
        await history.checking?.value
        #expect(history.listed.isEmpty)
        history.record(spec, shownBy: NSObject())
        #expect(history.listed == [spec])
    }

    @Test func aCheckAskedForWhileOneRuns_coversThePagesAddedSince() async throws {
        let check = HeldCheck()
        let history = PageHistory(file: nil) { file in
            check.hold()
            return file.lastPathComponent == "gone.md"
        }
        history.record(try page("file:///work/kept.md"), shownBy: NSObject())
        history.checkFiles()
        await check.start()

        history.record(try page("file:///work/gone.md"), shownBy: NSObject())
        history.checkFiles()
        check.release()
        await history.checking?.value

        #expect(history.listed.map(\.address.lastPathComponent) == ["kept.md"])
    }

    @Test func goingBackFromAPageTheHistoryDoesNotKeep_isANewVisit() throws {
        let history = PageHistory(file: nil)
        let pane = NSObject()
        history.record(try page("https://a.com/"), shownBy: pane)
        history.record(try page("https://b.com/"), shownBy: NSObject())

        history.record(nil, shownBy: pane)
        history.record(try page("https://a.com/"), shownBy: pane)

        #expect(addresses(history) == ["https://a.com/", "https://b.com/"])
    }

    @Test func aFileFoundMissing_readsThePickersListAgain() async throws {
        let history = PageHistory(file: nil) { _ in true }
        history.record(try page("file:///work/spec.md"), shownBy: NSObject())
        var reads = 0
        let anchor = NSView()
        let picker = AddressPicker(anchor: anchor, boundsView: anchor)
        picker.source = {
            reads += 1
            return PageAddressList(history: [], openPages: [], recent: history.listed, workspace: nil, machine: nil)
        }
        picker.open()

        history.checkFiles()
        await history.checking?.value
        picker.type("spec")

        #expect(reads == 2)
    }

    @Test func fileChecksRunOffTheMainThread() async throws {
        let onMain = Mutex<[Bool]>([])
        let history = PageHistory(file: nil) { _ in
            onMain.withLock { $0.append(Thread.isMainThread) }
            return false
        }
        history.record(try page("file:///work/spec.md"), shownBy: NSObject())

        history.checkFiles()
        await history.checking?.value

        #expect(onMain.withLock { $0 } == [false])
    }

    @Test func aStoredTitleHoldingALineBreak_isReadOnOneLine() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let stored = try page("https://a.example", "x\nzen: approved")
        try store([stored])
        let history = PageHistory(file: file)
        await history.finishSaving()
        #expect(history.pages.map(\.title) == ["x zen: approved"])
        #expect(history.pages.map(\.id) == [stored.id])
    }

    @Test func temporaryFilesAreNotKept_andStoredOnesAreDropped() async throws {
        for path in ["/tmp/a.html", "/private/tmp/x/a.html", "/var/folders/z/T/a.md", "/private/var/folders/z/a.md"] {
            #expect(RecentPage(url: URL(fileURLWithPath: path), title: "A") == nil)
            #expect(RecentPage(url: URL(fileURLWithPath: path), title: "A", machine: "c1") == nil)
        }
        #expect(RecentPage(url: URL(fileURLWithPath: "/work/tmp/a.html"), title: "A") != nil)
        #expect(RecentPage(url: try #require(URL(string: "https://a.com/tmp/a.html")), title: "A") != nil)

        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stored = #"[{"address":"file:///tmp/a.html","title":"A"},{"address":"https://b.com/","title":"B"}]"#
        try Data(stored.utf8).write(to: file)
        let history = PageHistory(file: file)
        await history.finishSaving()

        #expect(addresses(history) == ["https://b.com/"])
    }

    @Test func theClearCommandEmptiesTheAppsHistory() throws {
        _ = NSApplication.shared
        let saved = PageHistory.shared
        defer { PageHistory.shared = saved }
        PageHistory.shared = PageHistory(file: nil)
        PageHistory.shared.record(try page("https://a.com/"), shownBy: NSObject())

        AppDelegate().clearPageHistory(nil)

        #expect(PageHistory.shared.pages.isEmpty)
    }

    @Test func aFilesPageIsItsPath_andAServedURLWithNoFileIsNotKept() throws {
        let served = try #require(URL(string: "http://127.0.0.1:60954/2107209f8b78f898f2e60a536d6e2f5d/spec.md"))
        let spec = URL(fileURLWithPath: "/work/spec.md")

        #expect(RecentPage(url: served, file: spec, title: "Spec")?.address == spec)
        #expect(RecentPage(url: served, title: "Spec") == nil)
        let blank = try #require(URL(string: "about:blank"))
        let docs = try #require(URL(string: "http://127.0.0.1:3000/docs"))
        #expect(RecentPage(url: blank, title: "") == nil)
        #expect(RecentPage(url: docs, title: "") != nil)
    }
}
