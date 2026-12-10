import AppKit
import TerminalKit
import Testing
import ZenTermTestSupport
import os

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
final class ClipboardPasteTests {
    private let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.zenterm.tests.\(UUID().uuidString)"))
    private let copies = OSAllocatedUnfairLock<[Data]>(initialState: [])
    private let puts = OSAllocatedUnfairLock<[(data: Data, name: String, address: String)]>(initialState: [])
    private var holds: [NSResponder?] = []
    private var toasts: [ToastContent] = []
    private var remote: String? = "air/t7"
    private let surface = RecordingSurface()
    private let otherSurface = RecordingSurface()
    private let files = FileManager.default.temporaryDirectory.appending(path: "ClipboardPasteTests-\(UUID())")

    deinit {
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: files)
    }

    private static let controlV = TerminalKey(keyCode: 9, modifiers: .control, unshiftedCodepoint: 0x76)

    private func clipboardPaste(put: ClipboardPaste.Put? = nil) -> ClipboardPaste {
        let copies = copies
        let puts = puts
        let imagePaste = MachineImagePaste(
            pasteboard: pasteboard,
            hold: { [unowned self] responder in
                holds.append(responder)
                return remote.map { _ in HeldPaneInput(machine: "air") {} }
            },
            setImage: { png, _ in copies.withLock { $0.append(png) } })
        return ClipboardPaste(
            imagePaste: imagePaste,
            remoteAddress: { [unowned self] responder in responder === otherSurface.view ? "air/t8" : remote },
            put: put ?? { data, name, address in
                puts.withLock { $0.append((data, name, address)) }
                return "/there/\(name)"
            })
    }

    private func paste(_ clipboardPaste: ClipboardPaste) -> Task<Void, Never>? {
        clipboardPaste.paste(into: surface) { [unowned self] in toasts.append($0) }
    }

    @discardableResult
    private func file(named name: String, contents: Data?) throws -> URL {
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        let file = files.appending(path: name)
        if let contents {
            try contents.write(to: file)
        } else {
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        }
        return file
    }

    private func copyFiles(_ urls: [URL]) {
        pasteboard.clearContents()
        pasteboard.writeObjects(urls.map { $0 as NSURL })
        pasteboard.addTypes([.tiff], owner: nil)
        pasteboard.setData(Data([0x4D, 0x4D, 0x00, 0x2A]), forType: .tiff)
    }

    private func copyImage() {
        pasteboard.clearContents()
        pasteboard.setData(Data([0x89, 0x50, 0x4E, 0x47]), forType: .png)
    }

    @Test func anImageAloneOnAPaneOnAnotherMachinePressesControlV_afterHoldingThePaneForItsCopy() async throws {
        copyImage()
        let copy = paste(clipboardPaste())

        #expect(holds.map { $0 === surface.view } == [true])
        #expect(surface.inputs == [.press(Self.controlV)])
        await copy?.value
        #expect(copies.withLock { $0.count } == 1)
    }

    @Test func anImageAloneOnAPaneOfThisMacPressesControlV_andCopiesNothing() {
        copyImage()
        remote = nil

        #expect(paste(clipboardPaste()) == nil)

        #expect(surface.inputs == [.press(Self.controlV)])
        #expect(copies.withLock { $0.isEmpty })
    }

    @Test func aCopiedImageFileOnAPaneOfThisMacPastesItsPath_notControlV() throws {
        remote = nil
        let shot = try file(named: "CleanShot 2026-12-10.png", contents: Data([0x89, 0x50, 0x4E, 0x47]))
        copyFiles([shot])

        #expect(paste(clipboardPaste()) == nil)

        #expect(surface.inputs == [.paste(shot.path.replacing(" ", with: #"\ "#))])
        #expect(holds.isEmpty)
    }

    @Test func copiedFilesOnAPaneOnAnotherMachineGoThereFirst_thenTheirPathsTherePaste() async throws {
        let shot = try file(named: "CleanShot 2026-12-10.png", contents: Data([0x89, 0x50, 0x4E, 0x47]))
        let notes = try file(named: "notes.txt", contents: Data("hi".utf8))
        copyFiles([shot, notes])

        await paste(clipboardPaste())?.value

        #expect(puts.withLock { $0.map(\.name) } == ["CleanShot 2026-12-10.png", "notes.txt"])
        #expect(puts.withLock { $0.map(\.address) } == ["air/t7", "air/t7"])
        #expect(puts.withLock { $0.map(\.data) } == [Data([0x89, 0x50, 0x4E, 0x47]), Data("hi".utf8)])
        #expect(surface.inputs == [.paste(#"/there/CleanShot\ 2026-12-10.png /there/notes.txt"#)])
        #expect(holds.isEmpty)
        #expect(toasts.isEmpty)
    }

    @Test func aSecondPasteOfFilesSendsOnlyAfterTheFirstHasLanded() async throws {
        let large = try file(named: "large.mov", contents: Data("slow".utf8))
        let small = try file(named: "small.txt", contents: Data("fast".utf8))
        let (gate, open) = AsyncStream<Void>.makeStream()
        defer { open.finish() }
        let landed = OSAllocatedUnfairLock(initialState: 0)
        let started = OSAllocatedUnfairLock<[Int]>(initialState: [])
        let put: ClipboardPaste.Put = { _, name, _ in
            started.withLock { $0.append(landed.withLock { $0 }) }
            if name == "large.mov" { for await _ in gate {} }
            landed.withLock { $0 += 1 }
            return "/there/\(name)"
        }
        let clipboardPaste = clipboardPaste(put: put)

        copyFiles([large])
        let first = paste(clipboardPaste)
        copyFiles([small])
        let second = paste(clipboardPaste)
        await waitUntil("the first send to start") { started.withLock { $0.count } >= 1 }
        open.finish()
        await first?.value
        await second?.value

        #expect(started.withLock { $0 } == [0, 1])
        #expect(surface.inputs == [.paste("/there/large.mov"), .paste("/there/small.txt")])
    }

    @Test func aSendStuckOnOnePaneDoesNotHoldBackAnother() async throws {
        let large = try file(named: "large.mov", contents: Data("slow".utf8))
        let small = try file(named: "small.txt", contents: Data("fast".utf8))
        let (gate, open) = AsyncStream<Void>.makeStream()
        defer { open.finish() }
        let put: ClipboardPaste.Put = { _, name, _ in
            if name == "large.mov" { for await _ in gate {} }
            return "/there/\(name)"
        }
        let clipboardPaste = clipboardPaste(put: put)

        copyFiles([large])
        let stuck = paste(clipboardPaste)
        copyFiles([small])
        let other = clipboardPaste.paste(into: otherSurface) { _ in }
        await waitUntil("the other pane's paste") { [otherSurface] in !otherSurface.inputs.isEmpty }

        #expect(otherSurface.inputs == [.paste("/there/small.txt")])
        #expect(surface.inputs.isEmpty)
        open.finish()
        await stuck?.value
        await other?.value
    }

    @Test func aFileThatCannotGoPastesTheRest_andSaysWhy() async throws {
        let folder = try file(named: "assets", contents: nil)
        let large = try file(named: "large.mov", contents: Data())
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: UInt64(ClipboardPaste.maxFileBytes + 1))
        try handle.close()
        let refused = try file(named: "refused.txt", contents: Data("no".utf8))
        let notes = try file(named: "notes.txt", contents: Data("hi".utf8))
        let linkedFolder = files.appending(path: "linked")
        try FileManager.default.createSymbolicLink(at: linkedFolder, withDestinationURL: folder)
        let linkedLarge = files.appending(path: "linked.mov")
        try FileManager.default.createSymbolicLink(at: linkedLarge, withDestinationURL: large)
        copyFiles([folder, large, refused, notes, linkedFolder, linkedLarge])
        struct Refused: Error {}
        let put: ClipboardPaste.Put = { _, name, _ in
            guard name == "notes.txt" else { throw Refused() }
            return "/there/notes.txt"
        }

        await paste(clipboardPaste(put: put))?.value

        #expect(surface.inputs == [.paste("/there/notes.txt")])
        #expect(
            toasts == [
                ClipboardPaste.toast(
                    [
                        ("assets", .folder), ("large.mov", .tooLarge), ("refused.txt", .notSent), ("linked", .folder),
                        ("linked.mov", .tooLarge),
                    ], machine: "air")
            ])
    }

    @Test(arguments: [nil, "air/t7"])
    func aCopiedFileWhoseNameHasALineBreakPastesNothing_sendsNothing_andSaysSo(remote: String?) {
        self.remote = remote
        copyFiles([URL(fileURLWithPath: "/tmp/notes.txt"), URL(fileURLWithPath: "/tmp/a\nrm -rf ~.txt")])

        #expect(paste(clipboardPaste()) == nil)

        #expect(surface.inputs.isEmpty)
        #expect(puts.withLock { $0.isEmpty })
        #expect(toasts == [ClipboardPaste.controlCharacterToast])
    }

    @Test func textPastesTheText() {
        pasteboard.clearContents()
        pasteboard.setString("echo hi", forType: .string)

        #expect(paste(clipboardPaste()) == nil)

        #expect(surface.inputs == [.paste("echo hi")])
        #expect(holds.isEmpty)
    }
}
