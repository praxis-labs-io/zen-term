import AppKit
import PageKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct PageFailureCopyTests {
    @Test func aRefusedDevServerNamesItsPort() throws {
        let url = try #require(URL(string: "http://team.localhost:3000/"))
        let copy = PageFailureCopy(PageFailure(url: url, code: .cannotConnectToHost, message: "system words"))
        #expect(copy.title == "Can't Connect")
        #expect(shown(copy.message) == "Nothing is listening on team.localhost:3000. Start its server, then reload.")
    }

    @Test func anErrorWithNoCopyOfItsOwnNamesTheSiteNotTheSystemsWording() throws {
        let url = try #require(URL(string: "http://example.com/"))
        let copy = PageFailureCopy(
            PageFailure(url: url, code: .appTransportSecurityRequiresSecureConnection, message: "system words"))
        #expect(copy.title == "Page Didn't Load")
        #expect(shown(copy.message) == "ZenTerm couldn't load example.com.")
    }

    @Test func aServedFileNamesTheFileNotTheServersAddress() {
        let file = URL(fileURLWithPath: "/tmp/site/report.html")
        let copy = PageFailureCopy(PageFailure(url: file, code: .cannotConnectToHost, message: "system words"))
        #expect(shown(copy.message) == "ZenTerm couldn't show report.html.")
    }

    @Test func aMissingFileNamesTheFile() {
        let file = URL(fileURLWithPath: "/tmp/site/report.html")
        let copy = PageFailureCopy(PageFailure(url: file, code: nil, message: "No file", missing: .file))
        #expect(copy.title == "File Not Found")
        #expect(shown(copy.message) == "report.html was moved or deleted.")
    }

    @Test func aFileNameWithALineBreakStaysOnOneLine() {
        let file = URL(fileURLWithPath: "/tmp/site/two\nlines.html")
        let copy = PageFailureCopy(PageFailure(url: file, code: nil, message: "No file", missing: .file))
        #expect(shown(copy.message) == "two lines.html was moved or deleted.")
    }

    @Test func aMissingFolderNamesTheFolder() {
        let file = URL(fileURLWithPath: "/tmp/out/report.html")
        let copy = PageFailureCopy(PageFailure(url: file, code: nil, message: "not served", missing: .folder))
        #expect(copy.title == "Folder Not Found")
        #expect(shown(copy.message) == "The out folder was moved or deleted.")
    }

    @Test func aMissingFolderOpenedItselfNamesItself() {
        let folder = URL(fileURLWithPath: "/tmp/out", isDirectory: true)
        let copy = PageFailureCopy(PageFailure(url: folder, code: nil, message: "not served", missing: .folder))
        #expect(shown(copy.message) == "The out folder was moved or deleted.")
    }

    @Test func aMacOutOfReachNamesTheMacNotTheFile() {
        let file = URL(fileURLWithPath: "/tmp/out/report.html")
        let copy = PageFailureCopy(
            PageFailure(url: file, code: nil, message: "unreachable", missing: .machine("omakase-mini")))
        #expect(copy.title == "Can't Reach omakase-mini")
        #expect(shown(copy.message) == "The page loads when omakase-mini reconnects.")
    }

    @Test func aFailureOfZenTermsOwnKeepsItsMessage() {
        let copy = PageFailureCopy(PageFailure(url: nil, code: nil, message: "The machine has no ssh login."))
        #expect(copy.message == "The machine has no ssh login.")
    }

    @Test(arguments: [
        ("http://nonexistent-host.invalid/", URLError.Code.cannotFindHost, "nonexistent-host.invalid"),
        ("http://team-preview.localhost:8799/", URLError.Code.cannotConnectToHost, "team-preview.localhost:8799"),
        ("http://my-dev-box.example.com/", URLError.Code.timedOut, "my-dev-box.example.com"),
    ])
    func aNameInTheMessageNeverBreaksInsideItself(address: String, code: URLError.Code, name: String) throws {
        let url = try #require(URL(string: address))
        let message = PageFailureCopy(PageFailure(url: url, code: code, message: "system words")).message
        let start = try #require(shown(message).range(of: name)).lowerBound
        let offset = shown(message).distance(from: shown(message).startIndex, to: start)
        let withStop = (name + ".") as NSString
        let fits = withStop.size(withAttributes: [.font: ChromeType.font(.small)]).width.rounded(.up)
        for width in stride(from: fits, through: ChromeMetrics.PaneState.messageWidth, by: 2) {
            let breaks = lineStarts(of: message, wrappedAt: width).map { visibleOffset(of: $0, in: message) }
            #expect(
                breaks.allSatisfy { $0 <= offset || $0 >= offset + name.count },
                "\(name) breaks at \(width) pt: \(breaks)")
        }
    }

    private func shown(_ message: String) -> String {
        message.replacingOccurrences(of: "\u{2060}", with: "")
    }

    private func lineStarts(of message: String, wrappedAt width: CGFloat) -> [Int] {
        let storage = NSTextStorage(string: message, attributes: [.font: ChromeType.font(.small)])
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        var starts: [Int] = []
        layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(for: container)) { _, _, _, glyphs, _ in
            starts.append(layout.characterIndexForGlyph(at: glyphs.location))
        }
        return starts.dropFirst().map { $0 }
    }

    private func visibleOffset(of utf16Offset: Int, in message: String) -> Int {
        shown(String(message.utf16.prefix(utf16Offset)) ?? "").count
    }
}
