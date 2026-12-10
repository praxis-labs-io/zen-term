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
    private let puts = OSAllocatedUnfairLock<[(data: Data, name: String, address: String)]>(initialState: [])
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
        let puts = puts
        return ClipboardPaste(
            pasteboard: pasteboard,
            remotePane: { [unowned self] responder in
                responder === otherSurface.view ? ("air/t8", otherSurface) : remote.map { ($0, surface) }
            },
            put: put ?? { data, name, address in
                puts.withLock { $0.append((data, name, address)) }
                return "/there/\(name)"
            })
    }

    private func paste(_ clipboardPaste: ClipboardPaste) -> Task<Void, Never>? {
        clipboardPaste.paste(into: surface) { [unowned self] in toasts.append($0) }
    }

    private func controlV(_ clipboardPaste: ClipboardPaste, _ key: TypedKey = .controlV) throws -> Task<Void, Never>? {
        clipboardPaste.controlV(try key.event(), at: surface.view) { [unowned self] in toasts.append($0) }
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

    private static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    private static let image = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)

    private func copyImage(_ data: Data = png, as type: NSPasteboard.PasteboardType = .png) {
        pasteboard.clearContents()
        pasteboard.setData(data, forType: type)
    }

    @Test(arguments: [false, true])
    func anImageAloneOnAPaneOnAnotherMachineGoesThereAsAFile_andItsPathThereIsPasted(byControlV: Bool) async throws {
        copyImage()

        try await (byControlV ? controlV(clipboardPaste()) : paste(clipboardPaste()))?.value

        #expect(puts.withLock { $0.map(\.data) } == [Self.png])
        #expect(puts.withLock { $0.map(\.address) } == ["air/t7"])
        let name = try #require(puts.withLock { $0.first?.name })
        #expect(name.hasPrefix("zen-paste-") && name.hasSuffix(".png"))
        #expect(surface.inputs == [.paste("/there/\(name)")])
        #expect(toasts.isEmpty)
    }

    @Test(arguments: [
        ("public.jpeg", "jpg"), ("com.compuserve.gif", "gif"), ("org.webmproject.webp", "webp"),
    ])
    func anImageGoesWithItsOwnBytes(type: String, ext: String) async throws {
        copyImage(Data([1, 2, 3]), as: NSPasteboard.PasteboardType(type))

        try await controlV(clipboardPaste())?.value

        #expect(puts.withLock { $0.map(\.data) } == [Data([1, 2, 3])])
        #expect(puts.withLock { $0.first?.name.hasSuffix(".\(ext)") } == true)
    }

    @Test(arguments: [NSPasteboard.PasteboardType.tiff, NSPasteboard.PasteboardType("com.microsoft.bmp")])
    func aTIFFOrBMPGoesAsPNG(type: NSPasteboard.PasteboardType) async throws {
        let bytes = try #require(
            type == .tiff ? Self.image?.tiffRepresentation : Self.image?.representation(using: .bmp, properties: [:]))
        copyImage(bytes, as: type)

        try await controlV(clipboardPaste())?.value

        let sent = try #require(puts.withLock { $0.first })
        #expect(sent.data.starts(with: Self.png))
        #expect(NSBitmapImageRep(data: sent.data)?.pixelsWide == 2)
        #expect(sent.name.hasSuffix(".png"))
    }

    @Test func anImageWhoseFirstTypeHasNoDataGoesAsTheNextOne() async throws {
        pasteboard.clearContents()
        pasteboard.declareTypes([.png, .tiff], owner: nil)
        pasteboard.setData(try #require(Self.image?.tiffRepresentation), forType: .tiff)

        try await controlV(clipboardPaste())?.value

        let sent = try #require(puts.withLock { $0.first })
        #expect(sent.data.starts(with: Self.png))
        #expect(toasts.isEmpty)
    }

    @Test func anImageOverTheLimitTypesNothing_andSaysSo() async throws {
        copyImage(Data(count: ClipboardPaste.maxFileBytes + 1))

        try await controlV(clipboardPaste())?.value

        #expect(puts.withLock { $0.isEmpty })
        #expect(surface.inputs.isEmpty)
        #expect(toasts == [ClipboardPaste.imageToast(.tooLarge, machine: "air")])
        #expect(toasts.first?.message?.contains("8 MB") == true)
    }

    @Test func anImageThatDoesNotDecodeTypesNothing_andSaysSo() async throws {
        copyImage(Data([0x4D, 0x4D]), as: .tiff)

        try await controlV(clipboardPaste())?.value

        #expect(puts.withLock { $0.isEmpty })
        #expect(surface.inputs.isEmpty)
        #expect(toasts == [ClipboardPaste.imageToast(.notSent, machine: "air")])
    }

    @Test func aFailedImageSendTypesNothing_andSaysSo() async throws {
        copyImage()
        struct Refused: Error {}

        try await controlV(clipboardPaste(put: { _, _, _ in throw Refused() }))?.value

        #expect(surface.inputs.isEmpty)
        #expect(toasts == [ClipboardPaste.imageToast(.notSent, machine: "air")])
    }

    @Test func anImageChangedAfterTheKeypressTypesNothing() async throws {
        copyImage()
        let pasted = try controlV(clipboardPaste())
        copyImage(Data([9]), as: .tiff)

        await pasted?.value

        #expect(puts.withLock { $0.isEmpty })
        #expect(surface.inputs.isEmpty)
        #expect(toasts == [ClipboardPaste.imageToast(.notSent, machine: "air")])
    }

    @Test func anImageAloneOnAPaneOfThisMacPressesControlV_andSendsNothing() {
        copyImage()
        remote = nil

        #expect(paste(clipboardPaste()) == nil)

        #expect(surface.inputs == [.press(Self.controlV)])
        #expect(puts.withLock { $0.isEmpty })
    }

    @Test func controlVOnAPaneOfThisMacGoesOnAsTheKey() throws {
        copyImage()
        remote = nil

        #expect(try controlV(clipboardPaste()) == nil)

        #expect(surface.inputs.isEmpty)
        #expect(puts.withLock { $0.isEmpty })
    }

    @Test func controlVWithTextOnTheClipboardGoesOnAsTheKey() throws {
        pasteboard.clearContents()
        pasteboard.setString("echo hi", forType: .string)
        pasteboard.setData(Self.png, forType: .png)

        #expect(try controlV(clipboardPaste()) == nil)

        #expect(surface.inputs.isEmpty)
        #expect(puts.withLock { $0.isEmpty })
    }

    @Test func onlyAControlVPressIsTaken() throws {
        copyImage()
        let clipboardPaste = clipboardPaste()

        #expect(try controlV(clipboardPaste, .chord("v", .command, keyCode: 9)) == nil)
        #expect(try controlV(clipboardPaste, .chord("v", [.control, .shift], keyCode: 9)) == nil)
        #expect(try controlV(clipboardPaste, .character("v")) == nil)
        #expect(clipboardPaste.controlV(try TypedKey.controlV.event(isARepeat: true), at: surface.view) { _ in } == nil)
        #expect(try controlV(clipboardPaste, .chord("\u{43C}", .control, keyCode: 46)) == nil)
        #expect(puts.withLock { $0.isEmpty })
        #expect(ClipboardPaste.isControlV(try TypedKey.chord("\u{43C}", .control, keyCode: 9).event()))
    }

    @Test func copiedFilesOnControlVGoThereFirst_thenTheirPathsTherePaste() async throws {
        let notes = try file(named: "notes.txt", contents: Data("hi".utf8))
        let folder = try file(named: "assets", contents: nil)
        copyFiles([notes, folder])

        try await controlV(clipboardPaste())?.value

        #expect(puts.withLock { $0.map(\.name) } == ["notes.txt"])
        #expect(surface.inputs == [.paste("/there/notes.txt")])
        #expect(toasts == [ClipboardPaste.toast([("assets", .folder)], machine: "air")])
    }

    @Test func filesChangedAfterTheControlVTypeNothing_andSaySo() async throws {
        copyFiles([try file(named: "notes.txt", contents: Data("hi".utf8))])
        let pasted = try controlV(clipboardPaste())
        copyFiles([try file(named: "other.txt", contents: Data("no".utf8))])

        await pasted?.value

        #expect(puts.withLock { $0.isEmpty })
        #expect(surface.inputs.isEmpty)
        #expect(toasts == [ClipboardPaste.toast([("The copied files", .notSent)], machine: "air")])
    }

    @Test func aCopiedFileWhoseNameHasALineBreakTakesControlV_typesNothing_andSaysSo() async throws {
        copyFiles([URL(fileURLWithPath: "/tmp/a\nrm -rf ~.txt")])

        await (try #require(try controlV(clipboardPaste()))).value

        #expect(surface.inputs.isEmpty)
        #expect(puts.withLock { $0.isEmpty })
        #expect(toasts == [ClipboardPaste.controlCharacterToast])
    }

    @Test func aCopiedImageFileOnAPaneOfThisMacPastesItsPath_notControlV() throws {
        remote = nil
        let shot = try file(named: "CleanShot 2026-12-10.png", contents: Data([0x89, 0x50, 0x4E, 0x47]))
        copyFiles([shot])

        #expect(paste(clipboardPaste()) == nil)

        #expect(surface.inputs == [.paste(shot.path.replacing(" ", with: #"\ "#))])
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
    }
}
