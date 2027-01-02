import ArgumentParser
import ControlProtocol
import Foundation
import XCTest

@testable import zen

final class PageCommandTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "PageCommandTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private static func page(_ token: Int, name: String? = nil, parent: Int? = nil) -> ListResult.Pane {
        ListResult.Pane(
            token: token, drawer: nil, title: "Page", cwd: nil, busy: false, agent: nil, name: name, parent: parent,
            kind: Page.kind, url: "http://localhost:3000/")
    }

    private static func view(_ panes: [ListResult.Pane]) -> ViewResult {
        let tab = ViewResult.Tab(key: UUID(), id: "w1.t1", title: "", active: true, panes: panes)
        let workspace = ViewResult.Workspace(
            key: UUID(), title: "app", folder: "/src/app", machine: nil, configured: false, worktree: nil,
            active: true, tabs: [tab])
        return ViewResult(windows: [ViewResult.Window(id: "w1", key: true, workspaces: [workspace])])
    }

    func test_aFileThatExistsIsSentWhole_andAURLOrWordsAsTyped() throws {
        try Data().write(to: folder.appending(path: "report.html"))

        XCTAssertEqual(
            try Page.absolute("report.html", folder: folder.path),
            folder.appending(path: "report.html").standardizedFileURL.path)
        XCTAssertEqual(try Page.absolute("http://localhost:3000/a", folder: folder.path), "http://localhost:3000/a")
        XCTAssertEqual(try Page.absolute("localhost:3000/docs", folder: folder.path), "localhost:3000/docs")
        XCTAssertEqual(try Page.absolute("swift concurrency", folder: folder.path), "swift concurrency")
    }

    func test_aLocalhostPathIsAnAddress_andAFolderIsNoFile() throws {
        try FileManager.default.createDirectory(at: folder.appending(path: "docs"), withIntermediateDirectories: true)

        XCTAssertEqual(try Page.absolute("localhost/index.html", folder: folder.path), "localhost/index.html")
        XCTAssertEqual(try Page.absolute("docs", folder: folder.path), "docs")
    }

    func test_aNameATerminalAnswersToNeverReachesAPage_unlessThePageIsTheCallers() {
        let terminal = { (parent: Int?) in
            ListResult.Pane(
                token: 9, drawer: nil, title: "", cwd: nil, busy: false, agent: nil, name: "preview", parent: parent)
        }
        let others = Self.page(40, name: "preview", parent: 7)

        XCTAssertNil(try Page.find(.name("preview"), in: Self.view([others, terminal(3)]), caller: 3))
        XCTAssertNil(try Page.find(.name("preview"), in: Self.view([others, terminal(5)]), caller: 3))
        XCTAssertNil(try Page.find(.name("preview"), in: Self.view([others, terminal(5)]), caller: nil))
        let own = Self.page(41, name: "preview", parent: 3)
        XCTAssertEqual(try Page.find(.name("preview"), in: Self.view([terminal(5), own]), caller: 3)?.token, 41)
        XCTAssertThrowsError(try Page.find(.name("preview"), in: Self.view([terminal(3), own]), caller: 3)) { error in
            XCTAssertEqual(
                error as? ZenFailure,
                .app("2 of your panes are named preview: 9 and 41. Name one by its address. (ambiguous)"))
        }
    }

    func test_aPageNameThatMatchesATerminalAddressIsAmbiguous() {
        let terminal = ListResult.Pane(
            token: 9, address: "t7", drawer: nil, title: "", cwd: nil, busy: false, agent: nil)
        let view = Self.view([Self.page(40, name: "t7", parent: 3), terminal])

        XCTAssertThrowsError(try Page.find(.name("t7"), in: view, caller: 3)) { error in
            XCTAssertEqual(
                error as? ZenFailure, .app("t7 is the name of pane 40 and the address of pane 9. (ambiguous)"))
        }
        XCTAssertEqual(try Page.find(.token(40), in: view, caller: 3)?.token, 40)
    }

    func test_aMissingFileIsRefusedRatherThanSearchedFor() {
        for address in ["./missing.html", "/nowhere/missing.html", "missing.html"] {
            XCTAssertThrowsError(try Page.absolute(address, folder: folder.path), address)
        }
    }

    func test_aDestinationPathPassesThroughWithoutLocalValidationOrExpansion() throws {
        try Data().write(to: folder.appending(path: "notes.md"))
        for address in ["./missing.html", "/nowhere/missing.html", "~/notes.html", "notes.md"] {
            XCTAssertEqual(try Page.absolute(address, folder: folder.path, checkingFile: false), address)
        }
    }

    func test_aNameReachesTheCallersPageBeforeAnotherPanes() {
        let view = Self.view([Self.page(40, name: "app", parent: 7), Self.page(41, name: "app", parent: 3)])

        XCTAssertEqual(try Page.find(.name("app"), in: view, caller: 3)?.token, 41)
        XCTAssertEqual(try Page.find(.name("app"), in: view, caller: nil)?.token, 40)
        XCTAssertEqual(try Page.find(.token(41), in: view, caller: nil)?.token, 41)
    }

    func test_aCloseFindsByNameOnlyAPageTheCallerOpened() {
        let view = Self.view([Self.page(40, name: "docs", parent: 7), Self.page(41, name: "app", parent: 3)])

        XCTAssertEqual(try Page.find(.name("app"), for: .paneClose, in: view, caller: 3)?.token, 41)
        XCTAssertEqual(try Page.find(.token(40), for: .paneClose, in: view, caller: 3)?.token, 40)
        XCTAssertThrowsError(try Page.find(.name("docs"), for: .paneClose, in: view, caller: 3)) { error in
            XCTAssertEqual(
                error as? ZenFailure,
                .app("You started no pane named docs. Pane 40 has that name. Name it by its address. (refused)"))
        }
    }

    func test_aTerminalPaneIsNoPage() {
        let terminal = ListResult.Pane(token: 9, drawer: nil, title: "", cwd: nil, busy: false, agent: nil, name: "app")

        XCTAssertNil(try Page.find(.name("app"), in: Self.view([terminal]), caller: nil))
    }

    func test_openSendsANewTabWithoutSplit_andTakesOneOfSplitOrTab() throws {
        let open = try XCTUnwrap(
            try Zen.parseAsRoot(["pane", "open", "localhost:3000", "--split", "right"]) as? PaneCommands.Open)
        XCTAssertEqual(open.split, .right)
        XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "open", "localhost:3000", "--split", "down", "--tab"]))
        XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "open", " "]))
    }

    func test_openSendsItsViewport_andTakesNoOtherPlacementOrSizeWithIt() throws {
        let words = ["pane", "open", "localhost:3000", "--viewport", "390x844"]
        let args = try XCTUnwrap(try Zen.parseAsRoot(words) as? PaneCommands.Open).args(loading: "localhost:3000")
        XCTAssertEqual(args.viewport, .size(width: 390, height: 844))
        XCTAssertEqual(args.newTab, true)
        for more in [
            ["--split", "right"], ["--drawer", "right"], ["--scratch"], ["--float"],
            ["--split", "right", "--width", "0.5"],
            ["--split", "down", "--height", "0.5"],
        ] {
            XCTAssertThrowsError(try Zen.parseAsRoot(words + more)) {
                XCTAssertTrue(Zen.message(for: $0).hasPrefix("--viewport takes no --split"), "\(more)")
            }
        }
        for size in ["0x844", "390", "390.5x844", "9000x100"] {
            XCTAssertEqual(Zen.exitCode(parsing: ["pane", "open", "localhost:3000", "--viewport", size]), 2, size)
        }
    }

    func test_resizeTakesOneOfWidthHeightOrViewport() throws {
        let sizes = ["--width": "0.5", "--height": "440pt", "--viewport": "fill"]
        for (option, size) in sizes {
            XCTAssertNoThrow(try Zen.parseAsRoot(["pane", "resize", "app", option, size]), option)
            for (other, otherSize) in sizes where other != option {
                XCTAssertThrowsError(
                    try Zen.parseAsRoot(["pane", "resize", "app", option, size, other, otherSize]), option + other)
            }
        }
        XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "resize", "app"]))
    }

    func test_navigateTakesAnAddressOrOneHistoryMove() throws {
        let back = try XCTUnwrap(try Zen.parseAsRoot(["pane", "navigate", "app", "--back"]) as? PaneCommands.Navigate)
        XCTAssertEqual(back.navigation, .back)
        let load = try XCTUnwrap(
            try Zen.parseAsRoot(["pane", "navigate", "app", "localhost:3000"]) as? PaneCommands.Navigate)
        XCTAssertEqual(try load.target().word, "localhost:3000")
        XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "navigate", "app"]))
        XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "navigate", "app", "localhost:3000", "--reload"]))
        XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "navigate", "app", "--back", "--forward"]))
    }

    func test_navigateEvalAndConsoleTakeThePaneAsAnArgumentOrAnOption() throws {
        for words in [
            ["app", "localhost:3000"], ["--pane", "app", "localhost:3000"], ["localhost:3000", "--pane", "app"],
        ] {
            let load = try XCTUnwrap(try Zen.parseAsRoot(["pane", "navigate"] + words) as? PaneCommands.Navigate)
            XCTAssertEqual(try load.target().pane, .name("app"))
            XCTAssertEqual(try load.target().word, "localhost:3000")
        }
        for words in [["app", "--reload"], ["--pane", "app", "--reload"]] {
            let reload = try XCTUnwrap(try Zen.parseAsRoot(["pane", "navigate"] + words) as? PaneCommands.Navigate)
            XCTAssertEqual(try reload.target().pane, .name("app"))
            XCTAssertNil(try reload.target().word)
        }
        for words in [["40", "return 1"], ["--pane", "40", "return 1"]] {
            let eval = try XCTUnwrap(try Zen.parseAsRoot(["pane", "eval"] + words) as? PaneCommands.Eval)
            XCTAssertEqual(try eval.target().pane, .token(40))
            XCTAssertEqual(try eval.target().script, "return 1")
        }
        for words in [["app"], ["--pane", "app"]] {
            let console = try XCTUnwrap(try Zen.parseAsRoot(["pane", "console"] + words) as? PaneCommands.Console)
            XCTAssertEqual(console.pane, .name("app"))
        }
    }

    func test_aPageVerbRefusesNoPaneAndAPaneNamedTwice() {
        for words in [
            ["navigate", "--reload"], ["navigate", "--pane", "app"],
            ["navigate", "app", "localhost:3000", "--pane", "app"],
            ["navigate", "--pane", "app", "localhost:3000", "--reload"],
            ["eval"], ["eval", "app"], ["eval", "--pane", "app"], ["eval", "--pane", "app", " "],
            ["eval", "app", "return 1", "--pane", "app"],
            ["console"], ["console", "app", "--pane", "app"],
        ] {
            XCTAssertEqual(Zen.exitCode(parsing: ["pane"] + words), 2, words.joined(separator: " "))
        }
    }

    func test_aPageListsAsPageWithItsURL() {
        let list = ListResult(windows: [
            .init(
                id: "w1", key: true,
                workspaces: [
                    .init(
                        title: "app", folder: "/src/app", configured: false, worktree: nil, active: true,
                        tabs: [.init(id: "w1.t1", title: "", active: true, panes: [Self.page(40, name: "spec")])])
                ])
        ])

        XCTAssertEqual(
            ListTree.text(list).split(separator: "\n").last,
            "      40  page  named spec  Page  http://localhost:3000/")
    }

    func test_aSizedPageListsItsViewportAfterItsBounds() {
        let page = ListResult.Pane(
            token: 40, drawer: nil, title: "Page", cwd: nil, busy: false, agent: nil, kind: Page.kind,
            url: "http://localhost:3000/", bounds: .init(x: 0, y: 0, width: 1200, height: 800),
            viewport: .init(width: 390, height: 844))

        XCTAssertEqual(
            ListTree.text(page), "40  page  Page  1200×800  viewport 390×844  http://localhost:3000/")
    }

    func test_aMissingPageResolvesAgainstItsFolderAsAFolder() {
        let folder = "/zen-missing-\(UUID().uuidString)/app"

        XCTAssertThrowsError(try Page.absolute("./page.html", folder: folder)) {
            XCTAssertEqual($0 as? ZenFailure, .app("No file at \(folder)/page.html."))
        }
    }

    func test_readTakesLinks() throws {
        let read = try XCTUnwrap(try Zen.parseAsRoot(["pane", "read", "app", "--links"]) as? PaneCommands.Read)
        XCTAssertTrue(read.links)
        XCTAssertFalse(try XCTUnwrap(try Zen.parseAsRoot(["pane", "read", "app"]) as? PaneCommands.Read).links)
    }

    func test_eachLinkPrintsAsItsTextATabAndItsURL() {
        let links = [
            PageResult.Link(text: "Docs", url: "http://localhost:3000/docs"),
            PageResult.Link(text: "", url: "file:///tmp/a%20b.html"),
        ]
        XCTAssertEqual(Page.linkLines(links), "Docs\thttp://localhost:3000/docs\n\tfile:///tmp/a%20b.html")
    }

    func test_overflowLineGivesBothWidths() {
        XCTAssertEqual(
            Page.overflowLine(PageResult.Overflow(document: 1029, viewport: 1000)),
            "Overflow: the page is 1029 px wide in a 1000 px viewport, so it scrolls sideways.")
    }

    func test_downloadLinesNameEachFileItsStateAndWhyOneFailed() {
        let downloads = [
            PageResult.Download(path: "/Users/a/Downloads/ZenTerm 2.dmg", state: .done),
            PageResult.Download(path: "/Users/a/Downloads/big.zip", state: .inProgress),
            PageResult.Download(
                path: "/Users/a/Downloads/gone.zip", state: .failed, error: "The network connection was lost."),
        ]
        XCTAssertEqual(
            Page.downloadLines(downloads),
            "/Users/a/Downloads/ZenTerm 2.dmg\tdone\n/Users/a/Downloads/big.zip\tin progress\n"
                + "/Users/a/Downloads/gone.zip\tfailed\tThe network connection was lost.")
    }

    func test_openAndNavigateTakeWaitFor_andRefuseEmptyText() throws {
        let open = try XCTUnwrap(
            try Zen.parseAsRoot(["pane", "open", "localhost:3000", "--wait-for", "Ready"]) as? PaneCommands.Open)
        XCTAssertEqual(open.waitFor, "Ready")
        let navigate = try XCTUnwrap(
            try Zen.parseAsRoot(["pane", "navigate", "app", "--reload", "--wait-for", "Ready"])
                as? PaneCommands.Navigate)
        XCTAssertEqual(navigate.waitFor, "Ready")
        XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "open", "localhost:3000", "--wait-for", ""]))
        XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "navigate", "app", "--reload", "--wait-for", ""]))
    }

    func test_openTakesFloat_andNotWithASplitOrATab() throws {
        let open = try XCTUnwrap(
            try Zen.parseAsRoot(["pane", "open", "https://example.com/login", "--float"]) as? PaneCommands.Open)
        XCTAssertTrue(open.float)
        XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "open", "localhost:3000", "--float", "--split", "right"]))
        XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "open", "localhost:3000", "--float", "--tab"]))
        XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "open", "localhost:3000", "--float", "--width", "440pt"]))
        XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "open", "localhost:3000", "--float", "--height", "0.5"]))
        XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "open", "localhost:3000", "--float", "--wait-for", "Done"]))
        XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "open", "localhost:3000", "--float", "--outlive-parent"]))
    }

    func test_openTakesOutliveParent_andOmitsItByDefault() throws {
        let plain = try XCTUnwrap(try Zen.parseAsRoot(["pane", "open", "localhost:3000"]) as? PaneCommands.Open)
        XCTAssertNil(plain.args(loading: "localhost:3000").outliveParent)

        for flags in [
            ["--outlive-parent"],
            ["--tab", "--outlive-parent"],
            ["--split", "right", "--outlive-parent"],
            ["--split", "down", "--outlive-parent"],
            ["--drawer", "right", "--outlive-parent"],
            ["--scratch", "--outlive-parent"],
        ] {
            let open = try XCTUnwrap(
                try Zen.parseAsRoot(["pane", "open", "localhost:3000"] + flags) as? PaneCommands.Open, "\(flags)")
            XCTAssertEqual(open.args(loading: "localhost:3000").outliveParent, true, "\(flags)")
        }
    }

    func test_openTakesADrawer_andSendsNoNewTab_andForceOnlyWithOne() throws {
        let open = try XCTUnwrap(
            try Zen.parseAsRoot(["pane", "open", "localhost:3000", "--drawer", "right", "--force"])
                as? PaneCommands.Open)
        let args = open.args(loading: "localhost:3000")
        XCTAssertEqual(args.drawer, .right)
        XCTAssertEqual(args.force, true)
        XCTAssertNil(args.newTab)
        for extra in [
            ["--split", "right"], ["--tab"], ["--float"], ["--width", "440pt"], ["--height", "0.5"],
        ] {
            XCTAssertThrowsError(
                try Zen.parseAsRoot(["pane", "open", "localhost:3000", "--drawer", "right"] + extra), "\(extra)")
        }
        XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "open", "localhost:3000", "--drawer", "left"]))
        XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "open", "localhost:3000", "--force"]))
    }

    func test_openTakesScratch_andSendsNoNewTab_andRefusesAnotherPlaceOrSize() throws {
        let open = try XCTUnwrap(
            try Zen.parseAsRoot(["pane", "open", "localhost:3000", "--scratch", "--force", "--wait-for", "Ready"])
                as? PaneCommands.Open)
        let args = open.args(loading: "localhost:3000")
        XCTAssertEqual(args.scratch, true)
        XCTAssertEqual(args.force, true)
        XCTAssertEqual(args.waitFor, "Ready")
        XCTAssertNil(args.newTab)
        XCTAssertNil(args.focus)
        for extra in [
            ["--split", "right"], ["--tab"], ["--drawer", "right"], ["--float"], ["--width", "440pt"],
            ["--height", "0.5"],
        ] {
            XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "open", "localhost:3000", "--scratch"] + extra)) {
                XCTAssertTrue(Zen.message(for: $0).contains("takes no --split, --tab"), "\(extra)")
            }
        }
    }

    func test_aLoadThatWaitsForTextOutwaitsTheSettleAndTheTextWait() {
        let client = ControlClient(path: "/nowhere", caller: nil)
        XCTAssertEqual(Page.client(client).replyTimeout, 30)
        XCTAssertEqual(Page.client(client, waitingForText: true).replyTimeout, 45)
    }

    func test_evalTakesAPaneAndAScript() throws {
        let eval = try XCTUnwrap(try Zen.parseAsRoot(["pane", "eval", "app", "return 1"]) as? PaneCommands.Eval)
        XCTAssertEqual(try eval.target().pane, .name("app"))
        XCTAssertEqual(try eval.target().script, "return 1")
        XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "eval", "app", " "]))
    }

    func test_anAnimatedEvalFailsWhenThePageStopped_orWhenAnOlderZenTermIgnoredIt() throws {
        let eval = try XCTUnwrap(
            try Zen.parseAsRoot(["pane", "eval", "app", "return 1", "--animate"]) as? PaneCommands.Eval)
        XCTAssertTrue(eval.animate)
        let failure = PaneCommands.Eval.failure
        XCTAssertNil(failure(PageEvalResult(pane: 40, value: .null, animated: true), true))
        XCTAssertNil(failure(PageEvalResult(pane: 40, value: .null), false))
        XCTAssertEqual(
            failure(PageEvalResult(pane: 40, value: .null, animated: false, error: "Covered."), true), "Covered.")
        XCTAssertNotNil(failure(PageEvalResult(pane: 40, value: .null), true))
    }

    func test_consoleTakesAPaneAndAfter() throws {
        let console = try XCTUnwrap(
            try Zen.parseAsRoot(["pane", "console", "app", "--after", "12"]) as? PaneCommands.Console)
        XCTAssertEqual(console.pane, .name("app"))
        XCTAssertEqual(console.after, 12)
        XCTAssertNil(try XCTUnwrap(try Zen.parseAsRoot(["pane", "console", "app"]) as? PaneCommands.Console).after)
        XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "console", "app", "--after", "-1"]))
    }
}
