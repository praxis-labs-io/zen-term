import Foundation
import Testing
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
        typealias Carried = PageUserScripts.Carried
        #expect(Carried().themeCondition == nil)
        #expect(Carried(served: true).themeCondition == "true")
        #expect(Carried(markdown: true).themeCondition == PageMarkdown.rendersDocument)
        #expect(Carried(markdown: true, served: true).themeCondition == "true")
    }

    @Test func aServedAddressThePageHasYetToHoldIsServed_andADevServersIsNot() throws {
        let server = Folders()
        let folders = PageServedFolders(server: server)

        #expect(folders.serves(server.base.appending(path: "report.html")))
        #expect(!folders.serves(try #require(URL(string: "http://127.0.0.1:3000/report.html"))))
    }
}
