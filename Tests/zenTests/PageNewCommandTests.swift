import AgentSetup
import Foundation
import Testing
import ZenTermTestSupport

@testable import zen

@Suite(.leakChecked)
struct PageNewCommandTests {
    private let pages = URL(fileURLWithPath: "/home/ada/.zenterm/workspaces/app/pages")

    private func new(_ arguments: String...) throws -> PageCommands.New {
        try #require(try Zen.parseAsRoot(["page", "new"] + arguments) as? PageCommands.New)
    }

    private func keptPages() -> URL { pages }

    private func noPages() throws -> URL { throw ZenFailure.app("a path never reaches the kept pages") }

    @Test func aBareNameIsCopiedPrivateIntoTheWorkspacesPages() throws {
        var copied: [(path: String, isKept: Bool)] = []

        let lines = try new("tracker", "release").lines(in: "/work/app", pagesFolder: keptPages) { _, folder, isKept in
            copied.append((folder.path, isKept))
        }

        #expect(copied.map(\.path) == ["\(pages.path)/release"])
        #expect(copied.map(\.isKept) == [true])
        #expect(
            lines == [
                "\(pages.path)/release/index.html",
                "Read \(pages.path)/release/RECIPE.md before you edit the page.",
            ])
    }

    @Test(arguments: [
        ("./release", "/work/app/release"), ("../release", "/work/release"),
        (".build/release", "/work/app/.build/release"),
        (".release", "/work/app/.release"), ("pages/release", "/work/app/pages/release"),
        ("release/", "/work/app/release"),
        ("/tmp/release", "/tmp/release"), ("~/release", "\(NSHomeDirectory())/release"),
    ])
    func aPathIsCopiedWhereItPoints_withNoLookAtTheKeptPages(_ typed: String, _ folder: String) throws {
        var copied: [(path: String, isKept: Bool)] = []

        let lines = try new("blank", typed).lines(in: "/work/app", pagesFolder: noPages) { _, folder, isKept in
            copied.append((folder.path, isKept))
        }

        #expect(copied.map(\.path) == [folder])
        #expect(copied.map(\.isKept) == [false])
        #expect(lines.first == "\(folder)/index.html")
    }

    @Test func aNameAlreadyKeptSaysToUpdateThatPage() throws {
        let command = try new("tracker", "release")

        let failure = #expect(throws: ZenFailure.self) {
            try command.lines(in: "/work", pagesFolder: keptPages) { _, folder, _ throws(PageTemplateError) in
                throw .folderExists(folder.path)
            }
        }

        #expect(failure?.exitCode == ZenFailure.appErrorCode)
        #expect(failure?.message.contains("\(pages.path)/release. Update that page") == true)
    }

    @Test func anUnknownTemplateIsAUsageErrorThatListsTheTemplates_andCopiesNothing() throws {
        var copies = 0
        let command = try new("wrapup", "page")

        let failure = #expect(throws: ZenFailure.self) {
            try command.lines(in: "/work", pagesFolder: noPages) { _, _, _ in copies += 1 }
        }

        #expect(failure?.exitCode == ZenFailure.usageCode)
        #expect(failure?.message.contains("No page template is named wrapup") == true)
        for template in PageTemplate.allCases {
            #expect(failure?.message.contains("  \(template.rawValue) ") == true)
        }
        #expect(copies == 0)
    }

    @Test(arguments: [
        (PageTemplateError.folderExists("/work/page"), "/work/page already exists"),
        (.notBundled, "can't find the page templates"),
        (.copyFailed("/work/page", "disk full"), "disk full"),
    ])
    func aFailedCopyEndsWithItsReasonAndNoPagePath(_ error: PageTemplateError, _ reason: String) throws {
        let command = try new("designs", "./page")

        let failure = #expect(throws: ZenFailure.self) {
            try command.lines(in: "/work", pagesFolder: noPages) { _, _, _ throws(PageTemplateError) in throw error }
        }

        #expect(failure?.exitCode == ZenFailure.appErrorCode)
        #expect(failure?.message.contains(reason) == true)
    }

    @Test func theHelpListsEveryTemplateWithItsLine() {
        let help = PageCommands.New.helpMessage(columns: 200)

        for template in PageTemplate.allCases {
            #expect(help.contains("\(template.rawValue) "))
            #expect(help.contains(template.summary))
        }
    }

    @Test func bothArgumentsAreRequired() {
        #expect(throws: (any Error).self) { try Zen.parseAsRoot(["page", "new", "tracker"]) }
        #expect(throws: (any Error).self) { try Zen.parseAsRoot(["page", "new"]) }
    }
}
