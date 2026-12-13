import Foundation
import PageKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
struct PageAddressTests {
    @Test func aLineBreakInsideTheAddressIsRefused() {
        #expect(throws: PageAddress.Refusal.controlCharacter) {
            try PageAddress.url(from: "http://localhost:3000/a\nhttp://localhost:3000/b")
        }
        #expect(throws: PageAddress.Refusal.controlCharacter) { try PageAddress.url(from: "localhost:3000/\ta") }
    }

    @Test func surroundingWhitespaceIsTrimmed() throws {
        #expect(try PageAddress.url(from: "  localhost:3000/docs\n").absoluteString == "http://localhost:3000/docs")
    }

    @Test func emptyTextIsRefused() {
        #expect(throws: PageAddress.Refusal.empty) { try PageAddress.url(from: " \n ") }
    }

    @Test func aWebURLWithoutAHostIsRefused() {
        #expect(throws: PageAddress.Refusal.noHost) { try PageAddress.url(from: "http://") }
        #expect(throws: PageAddress.Refusal.noHost) { try PageAddress.url(from: "https:docs") }
    }

    @Test func hostsURLsAndWordsResolveAsBefore() throws {
        #expect(try PageAddress.url(from: "example.com").absoluteString == "https://example.com")
        #expect(try PageAddress.url(from: "https://example.com/a?b=c").absoluteString == "https://example.com/a?b=c")
        #expect(try PageAddress.url(from: "swift concurrency").host() == "duckduckgo.com")
    }

    @Test func aFolderIsNoFileToOpen() throws {
        let parent = FileManager.default.temporaryDirectory.appending(
            path: "PageAddressTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: parent.appending(path: "docs"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }

        #expect(try PageAddress.page(from: "./docs", folder: parent) == nil)
    }

    @Test func aBracketedLoopbackAddressLoadsOverHTTP() throws {
        #expect(try PageAddress.url(from: "[::1]:3000/docs").absoluteString == "http://[::1]:3000/docs")
    }

    @Test func pageNamesOnlyWhatLoadsAPage_andLeavesASearchToURL() throws {
        #expect(try PageAddress.page(from: "localhost:3000")?.absoluteString == "http://localhost:3000")
        #expect(try PageAddress.page(from: "https://example.com")?.absoluteString == "https://example.com")
        #expect(try PageAddress.page(from: "swift concurrency") == nil)
        #expect(try PageAddress.page(from: "settings") == nil)
        #expect(throws: PageAddress.Refusal.empty) { try PageAddress.page(from: " ") }
    }
}
