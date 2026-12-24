import AgentSetup
import Foundation
import Testing
import ZenTermTestSupport

@testable import zen

@Suite(.leakChecked)
struct PageNewCommandTests {
    private func new(_ arguments: String...) throws -> PageCommands.New {
        try #require(try Zen.parseAsRoot(["page", "new"] + arguments) as? PageCommands.New)
    }

    @Test func printsThePageAndTheRecipeToRead_andCopiesIntoTheFolderNamedFromTheCurrentOne() throws {
        var copied: [(PageTemplate, String)] = []

        let lines = try new("tracker", "pages/release").lines(in: "/work/app") { template, folder in
            copied.append((template, folder.path))
        }

        #expect(copied.map(\.0) == [.tracker])
        #expect(copied.map(\.1) == ["/work/app/pages/release"])
        #expect(
            lines == [
                "/work/app/pages/release/index.html",
                "Read /work/app/pages/release/RECIPE.md before you edit the page.",
            ])
    }

    @Test func anAbsoluteFolderIsUsedAsGiven() throws {
        let lines = try new("spec", "/tmp/pages/plan").lines(in: "/work/app") { _, _ in }

        #expect(lines.first == "/tmp/pages/plan/index.html")
    }

    @Test func anUnknownTemplateIsAUsageErrorThatListsTheTemplates_andCopiesNothing() throws {
        var copies = 0
        let command = try new("wrapup", "page")

        let failure = #expect(throws: ZenFailure.self) { try command.lines(in: "/work") { _, _ in copies += 1 } }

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
        let command = try new("designs", "page")

        let failure = #expect(throws: ZenFailure.self) {
            try command.lines(in: "/work") { _, _ throws(PageTemplateError) in throw error }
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
