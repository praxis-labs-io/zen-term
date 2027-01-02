import Foundation
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
struct TypedAddressTests {
    @Test func aFileThatExistsIsThePage_andAFolderOrAMissingFileIsNot() throws {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: "TypedAddressTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder.appending(path: "docs"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "docs/a b.html").standardizedFileURL
        try Data().write(to: file)

        #expect(try TypedAddress.page(from: "./docs/../docs/a b.html", folder: folder) == file)
        #expect(try TypedAddress.page(from: file.path) == file)
        #expect(try TypedAddress.page(from: "docs", folder: folder) == nil)
        #expect(try TypedAddress.page(from: "docs/missing", folder: folder) == nil)
    }

    @Test func aMissingFileIsRefusedOnlyWhenOneIsRequired() throws {
        let missing = "/no-such-folder/index.html"
        #expect(throws: PageRefusal.UnresolvedFile(path: missing)) {
            try TypedAddress.url(from: missing, requiringFile: true)
        }
        #expect(try TypedAddress.url(from: missing).host() == "duckduckgo.com")
    }

    @Test func aWebAddressWithoutAHostIsRefused_andOneTheParserCannotReadIsASearch() throws {
        #expect(throws: PageRefusal.NoHost) { try TypedAddress.url(from: "http://") }
        #expect(throws: PageRefusal.NoHost) { try TypedAddress.url(from: "https:docs") }
        #expect(try TypedAddress.url(from: "http://localhost:abc").host() == "duckduckgo.com")
    }

    @Test func pageNamesOnlyWhatLoadsAPage_andLeavesASearchToURL() throws {
        #expect(try TypedAddress.page(from: " [::1]:3000/docs\n")?.absoluteString == "http://[::1]:3000/docs")
        #expect(try TypedAddress.page(from: "https://example.com")?.absoluteString == "https://example.com")
        #expect(try TypedAddress.page(from: "swift concurrency") == nil)
        #expect(
            try TypedAddress.url(from: "swift concurrency").absoluteString
                == "https://duckduckgo.com/?q=swift%20concurrency")
        #expect(throws: PageRefusal.Empty) { try TypedAddress.page(from: " ") }
    }

    @Test func aPathOnAnotherMachineNamesAFileThereWithoutLookingAtThisMacsDisk() throws {
        let folder = URL(fileURLWithPath: "/home/drew/site", isDirectory: true)
        let absolute = "/home/drew/notes/index.html"
        #expect(
            try TypedAddress.url(from: absolute, local: false, requiringFile: true) == URL(fileURLWithPath: absolute))
        #expect(
            try TypedAddress.url(from: "./page.html", folder: folder, local: false)
                == URL(fileURLWithPath: "/home/drew/site/page.html"))
        #expect(throws: PageRefusal.HomeOnAnotherMachine) {
            try TypedAddress.url(from: "~/notes.html", local: false)
        }
    }

    @Test(arguments: [
        ("HTTP://User:pw@%6cocalHost:80?q=1#f", "http://User:pw@localhost/?q=1#f"),
        ("https://example.com:8443/a%20b", "https://example.com:8443/a%20b"),
        ("http://localhost:99999999999999999999/x", "http://localhost:99999999999999999999/x"),
        ("http://%41.com", "http://a.com/"),
        ("file:///Docs/A.html", "file:///Docs/A.html"),
    ])
    func webKitFormChangesOnlyWhatWebKitDoes(_ address: String, _ form: String) throws {
        let url = try #require(URL(string: address))
        #expect(url.webKitForm.absoluteString == form)
    }

    @Test(arguments: [
        "http://localhost:3000/", "https://APP.localhost", "http://127.0.0.1", "http://[::1]:80/x", "http://0.0.0.0:1",
        "http://user:password@localhost/",
    ])
    func anAddressWhoseHostIsThisMachineIsLoopback(_ address: String) throws {
        let url = try #require(URL(string: address))
        #expect(url.isLoopback)
    }

    @Test(arguments: [
        "http://localhost.example.com/", "http://127.0.0.1.example.com/", "http://localhost@example.com/",
        "http://localhost:80@example.com/", "http://example.com/.localhost", "http://example.com/#.localhost",
        "http://example.com/?a=.localhost", "http://example.com#@localhost", "http://localhost./", "file:///localhost",
        "ftp://localhost/", "about:blank", "//localhost/", "localhost",
    ])
    func anAddressThatOnlyMentionsLoopbackIsNot(_ address: String) throws {
        let url = try #require(URL(string: address))
        #expect(!url.isLoopback)
    }
}
