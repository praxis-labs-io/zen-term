import Foundation
import Testing
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
struct ServedPagePathTests {
    @Test func aServedPathCannotMoveAboveItsRegisteredFolder() throws {
        let folder = URL(fileURLWithPath: "/tmp/site", isDirectory: true)
        let base = try #require(URL(string: "http://127.0.0.1:4000/site/"))
        let outside = try #require(URL(string: base.absoluteString + "sub%2f%2e%2e%2f%2e%2e%2foutside.html"))
        let inside = try #require(URL(string: base.absoluteString + "sub/inside.html"))

        #expect(PageServedFolders.file(at: outside, under: base, in: folder) == nil)
        #expect(
            PageServedFolders.file(at: inside, under: base, in: folder) == folder.appending(path: "sub/inside.html"))
    }

    @Test func aServedFileKeepsTheSectionAndQueryItsLinkNames() throws {
        let folder = URL(fileURLWithPath: "/tmp/site", isDirectory: true)
        let base = try #require(URL(string: "http://127.0.0.1:4000/site/"))
        let link = try #require(URL(string: base.absoluteString + "my%20guide.md?view=a%26b#set%20up"))
        let file = try #require(PageServedFolders.file(at: link, under: base, in: folder)).withPlace(of: link)

        #expect(file.path == "/tmp/site/my guide.md")
        #expect(PageServedFolders.servedURL(of: file, in: folder, at: base) == link)
    }
}
