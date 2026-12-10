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

    @Test func textPastesAsItIs() {
        copy(["echo hi" as NSString])

        #expect(TerminalPaste(pasteboard) == .text("echo hi"))
        #expect(TerminalPaste.text(pasteboard) == "echo hi")
    }

    @Test func copiedFilesPasteAsShellEscapedFullPaths_joinedBySpaces() {
        let files = [URL(fileURLWithPath: "/tmp/My Report (final).pdf"), URL(fileURLWithPath: "/tmp/it's")]
        copy(files.map { $0 as NSURL })

        #expect(TerminalPaste(pasteboard) == .files(files))
        #expect(TerminalPaste.text(pasteboard) == #"/tmp/My\ Report\ \(final\).pdf /tmp/it\'s"#)
        #expect(TerminalPaste.typed(paths: files.map(\.path)) == #"/tmp/My\ Report\ \(final\).pdf /tmp/it\'s"#)
    }

    @Test(arguments: ["/Users/me/notes.txt", "/Users/me/CleanShot 2026-12-10.png"])
    func aFileCopiedInFinderPastesAsItsPath_notItsIcon(path: String) {
        copyFinderFile(path)

        #expect(TerminalPaste(pasteboard) == .files([URL(fileURLWithPath: path)]))
    }

    @Test func aSpaceBeforeACombiningMarkIsStillEscaped() {
        #expect(TerminalPaste.typed(paths: ["/tmp/a \u{301}b"]) == "/tmp/a\\ \u{301}b")
    }

    @Test(arguments: ["/tmp/a\nb.txt", "/tmp/a\rb.txt", "/tmp/a\u{1B}b.txt", ""])
    func aPathWithAControlCharacterIsNeverTyped(path: String) {
        copy([URL(fileURLWithPath: "/tmp/fine.txt") as NSURL, URL(fileURLWithPath: "/tmp/a\nb.txt") as NSURL])

        #expect(TerminalPaste.typed(paths: ["/tmp/fine.txt", path]) == nil)
        #expect(TerminalPaste.text(pasteboard) == "/tmp/fine.txt")
    }

    @Test func anImageAlonePastesAsAnImage() {
        pasteboard.clearContents()
        pasteboard.setData(Data([0x89, 0x50, 0x4E, 0x47]), forType: .png)

        #expect(TerminalPaste(pasteboard) == .image)
        #expect(TerminalPaste.text(pasteboard) == nil)
    }

    @Test func copiedTextWithAPictureOfItPastesTheText() {
        pasteboard.clearContents()
        pasteboard.setString("A1\tB1", forType: .string)
        pasteboard.setData(Data([0x89, 0x50, 0x4E, 0x47]), forType: .png)

        #expect(TerminalPaste(pasteboard) == .text("A1\tB1"))
    }

    @Test func anEmptyClipboardPastesNothing() {
        pasteboard.clearContents()

        #expect(TerminalPaste(pasteboard) == nil)
    }
}
