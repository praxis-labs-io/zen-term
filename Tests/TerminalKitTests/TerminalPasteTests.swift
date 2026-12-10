import AppKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@MainActor
@Suite(.leakChecked)
final class TerminalPasteTests {
    private let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.zenterm.tests.\(UUID().uuidString)"))

    deinit {
        pasteboard.releaseGlobally()
    }

    private func copy(_ items: [NSPasteboardWriting]) {
        pasteboard.clearContents()
        pasteboard.writeObjects(items)
    }

    private func copyFinderFile(_ path: String) {
        copy([URL(fileURLWithPath: path) as NSURL])
        pasteboard.addTypes([.tiff], owner: nil)
        pasteboard.setData(Data([0x4D, 0x4D, 0x00, 0x2A]), forType: .tiff)
    }

    @Test func textPastesAsItIs_andHoldsNoImage() {
        copy(["echo hi" as NSString])

        #expect(TerminalPaste.text(pasteboard) == "echo hi")
        #expect(!TerminalPaste.holdsImage(pasteboard))
    }

    @Test func copiedFilesPasteAsShellEscapedFullPaths_joinedBySpaces() {
        copy([URL(fileURLWithPath: "/tmp/My Report (final).pdf") as NSURL, URL(fileURLWithPath: "/tmp/it's") as NSURL])

        #expect(TerminalPaste.text(pasteboard) == #"/tmp/My\ Report\ \(final\).pdf /tmp/it\'s"#)
    }

    @Test func aFileCopiedInFinderPastesItsPath_notItsName_andHoldsNoImage() {
        copyFinderFile("/Users/me/notes.txt")

        #expect(TerminalPaste.text(pasteboard) == "/Users/me/notes.txt")
        #expect(!TerminalPaste.holdsImage(pasteboard))
    }

    @Test func aBareImageHoldsAnImage_andHasNoText() {
        pasteboard.clearContents()
        pasteboard.setData(Data([0x89, 0x50, 0x4E, 0x47]), forType: .png)

        #expect(TerminalPaste.holdsImage(pasteboard))
        #expect(TerminalPaste.text(pasteboard) == nil)
    }

    @Test func copiedTextWithAPictureOfItPastesTheText() {
        pasteboard.clearContents()
        pasteboard.setString("A1\tB1", forType: .string)
        pasteboard.setData(Data([0x89, 0x50, 0x4E, 0x47]), forType: .png)

        #expect(!TerminalPaste.holdsImage(pasteboard))
        #expect(TerminalPaste.text(pasteboard) == "A1\tB1")
    }

    @Test(arguments: ["/tmp/CleanShot 2026-12-10.png", "/tmp/photo.JPG", "/tmp/scan.tiff"])
    func oneCopiedImageFileHoldsAnImage(path: String) {
        copyFinderFile(path)

        #expect(TerminalPaste.holdsImage(pasteboard))
    }

    @Test func twoCopiedImageFilesHoldNoImage() {
        copy([URL(fileURLWithPath: "/tmp/a.png") as NSURL, URL(fileURLWithPath: "/tmp/b.png") as NSURL])

        #expect(!TerminalPaste.holdsImage(pasteboard))
    }

    @Test(arguments: ["/tmp/logo.svg", "/tmp/report.pdf", "/tmp/folder.png/", "/tmp/README"])
    func aCopiedFileThatIsNotABitmapImageHoldsNoImage(path: String) {
        copy([URL(fileURLWithPath: path) as NSURL])

        #expect(!TerminalPaste.holdsImage(pasteboard))
    }
}
