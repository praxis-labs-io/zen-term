import Foundation
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@Suite(.leakChecked)
struct LinkedFileTests {
    @Test(arguments: [
        ("/w/a.swift:12:5", ["/w/a.swift:12:5", "/w/a.swift"]), ("/w/a.swift:12", ["/w/a.swift:12", "/w/a.swift"]),
        ("/w/a.swift", ["/w/a.swift"]), ("/w/a:b.md", ["/w/a:b.md"]), (":12", [":12"]),
    ])
    func aPathWithALineNumberAlsoNamesTheFileWithoutIt(path: String, names: [String]) {
        #expect(LinkedFile.paths(namedBy: path) == names)
    }

    @Test(arguments: [
        ("/w/a.swift:12:5", 12), ("/w/a.swift:12", 12), ("/w/a.swift", nil), ("/w/a:b.md", nil), (":12", nil),
        ("/w/a.swift:0", nil), ("/w/a.swift:99999999999999999999", nil),
    ])
    func aPathNamesTheLineItEndsWith(path: String, line: Int?) {
        #expect(LinkedFile.line(namedBy: path) == line)
    }

    @Test func theFileAsWrittenWinsWhenItExists() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "LinkedFileTests-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let bare = folder.appending(path: "log")
        let numbered = folder.appending(path: "log:42")

        #expect(LinkedFile.existing(numbered) == nil)
        try Data().write(to: bare)
        #expect(LinkedFile.existing(numbered)?.path == bare.path)
        try Data().write(to: numbered)
        #expect(LinkedFile.existing(numbered)?.path == numbered.path)
    }
}
