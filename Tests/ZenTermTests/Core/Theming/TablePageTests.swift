import Foundation
import JavaScriptCore
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct TablePageTests {
    private struct Rows: Decodable, Equatable {
        struct Row: Decodable, Equatable {
            let line: Int
            let cells: [String]
        }
        let rows: [Row]
        let end: Int
        let isWhole: Bool
        var cells: [[String]] { rows.map(\.cells) }
    }

    private func read(_ text: String, by delimiter: String = ",", limit: Int = 100) throws -> Rows {
        let parser = try #require(PageTheme.resource("csv", "js", in: "page"))
        let context = try #require(JSContext())
        context.setObject([text, delimiter, limit], forKeyedSubscript: "asked" as NSString)
        let json = context.evaluateScript(parser + "\nJSON.stringify(delimitedRows(...asked))")?.toString()
        #expect(context.exception == nil, "\(context.exception?.toString() ?? "")")
        return try JSONDecoder().decode(Rows.self, from: Data(#require(json).utf8))
    }

    @Test func aQuotedFieldKeepsItsCommasQuotesAndLineBreaksInOneCell() throws {
        let read = try read("name,note\nA,\"x, \"\"y\"\"\nz\"\n\"\"\"\",2\n")

        #expect(read.cells == [["name", "note"], ["A", "x, \"y\"\nz"], ["\"", "2"]])
        #expect(read.rows.map(\.line) == [1, 2, 4], "a row is found by the line it starts on")
    }

    @Test(arguments: [
        ("a,\r\n,b\r\n", [["a", ""], ["", "b"]]),
        ("a\n\nb", [["a"], ["b"]]),
        ("5\" pipe,2", [["5\" pipe", "2"]]),
        ("a,\"open\nend", [["a", "open\nend"]]),
        ("a\tb,c", [["a\tb", "c"]]),
        ("", []),
    ])
    func everyOtherFieldIsReadAsWritten(_ text: String, _ cells: [[String]]) throws {
        #expect(try read(text).cells == cells)
    }

    @Test func aTabSeparatedFileIsSplitAtItsTabs() throws {
        #expect(try read("a\tb,c", by: "\t").cells == [["a", "b,c"]])
    }

    @Test func aLongFileIsCutAfterTheRowThatReachesTheLimit() throws {
        let cut = try read("a,b\n1,2\n3,4\n", limit: 3)

        #expect(cut.cells == [["a", "b"], ["1", "2"]])
        #expect(!cut.isWhole)
        #expect(cut.end == 3, "a line from here on names no row shown")
        #expect(try read("a,b\n1,2\n", limit: 4).isWhole)
    }
}
