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
}
