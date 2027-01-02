import Foundation
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
@MainActor
struct PageUserScriptsTests {
    private final class Folders: PageFolderServer {
        let base = URL(string: "http://127.0.0.1:4555/token/")!

        func serve(_ folder: URL, on machine: String?, for page: ServedPage) async throws -> URL { base }
        func keep(_ folders: Set<URL>, for page: ServedPage) {}
        func folder(serving url: URL) -> (folder: URL, base: URL)? {
            url.absoluteString.hasPrefix(base.absoluteString) ? (URL(filePath: "/site/"), base) : nil
        }
    }

    @Test func onlyAServedPageOrRenderedMarkdownTakesTheTheme() {
        func carried(markdown: Bool = false, served: Bool = false) -> PageScripts {
            PageScripts(markdown: markdown, served: served, bridge: served, code: false, table: false)
        }
        #expect(pageThemeWhen(scripts: carried()) == .never)
        #expect(pageThemeWhen(scripts: carried(served: true)) == .always)
        #expect(pageThemeWhen(scripts: carried(markdown: true)) == .rendersMarkdown)
        #expect(pageThemeWhen(scripts: carried(markdown: true, served: true)) == .always)
    }

    @Test func onlyAServedFileThatCanBeTextCarriesTheCodeRenderer() throws {
        let scripts = PageUserScripts(
            markdown: nil, baseStylesheet: nil, code: PageCode(highlighter: "", renderer: "", stylesheet: ""))
        func carries(_ name: String, served: Bool = true) throws -> Bool {
            let url = try #require(URL(string: "http://127.0.0.1:4555/token/\(name)"))
            scripts.carry(for: url, served: served, loopback: true, in: nil)
            return scripts.carried.code
        }

        #expect(try carries("App.swift#L42"))
        #expect(try carries("Makefile"))
        #expect(try !carries("App.swift", served: false))
        #expect(try !carries("index.html"))
        #expect(try !carries("notes.md"))
        #expect(try !carries("docs/"))
        #expect(try !carries("sales.csv"))
    }

    @Test func onlyAServedDelimitedFileCarriesTheTableRenderer() throws {
        let scripts = PageUserScripts(
            markdown: nil, baseStylesheet: nil, table: PageTable(renderer: "", stylesheet: ""))
        func carries(_ name: String, served: Bool = true) throws -> Bool {
            let url = try #require(URL(string: "http://127.0.0.1:4555/token/\(name)"))
            scripts.carry(for: url, served: served, loopback: true, in: nil)
            return scripts.carried.table
        }

        #expect(try carries("sales.csv#L42"))
        #expect(try carries("SALES.TSV"))
        #expect(try !carries("sales.csv", served: false))
        #expect(try !carries("App.swift"))
    }

    @Test func aServedAddressThePageHasYetToHoldIsServed_andADevServersIsNot() throws {
        let server = Folders()
        let folders = PageServedFolders(server: server)

        #expect(folders.serves(server.base.appending(path: "report.html")))
        #expect(!folders.serves(try #require(URL(string: "http://127.0.0.1:3000/report.html"))))
    }
}
