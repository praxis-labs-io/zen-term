import AppKit
import TerminalKit
import Testing
import ZenTermTestSupport
import os

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
final class MachineImagePasteTests {
    private let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.zenterm.tests.\(UUID().uuidString)"))
    private let copies = OSAllocatedUnfairLock<[(png: Data, machine: String)]>(initialState: [])
    private let releases = OSAllocatedUnfairLock(initialState: 0)
    private var holds: [NSResponder?] = []
    private var toasts: [ToastContent] = []
    private var heldMachine: String? = "air"
    private let files = FileManager.default.temporaryDirectory.appending(path: "MachineImagePasteTests-\(UUID())")

    deinit {
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: files)
    }

    private static let png = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)

    private func paste(
        holdLimit: Duration = .seconds(60), setImage: MachineImagePaste.SetImage? = nil
    ) -> MachineImagePaste {
        let copies = copies
        let releases = releases
        return MachineImagePaste(
            pasteboard: pasteboard, holdLimit: holdLimit,
            hold: { [unowned self] responder in
                holds.append(responder)
                return heldMachine.map { HeldPaneInput(machine: $0) { releases.withLock { $0 += 1 } } }
            },
            setImage: setImage ?? { png, machine in copies.withLock { $0.append((png, machine)) } })
    }

    private func press(_ paste: MachineImagePaste, _ key: TypedKey = .controlV) throws -> Task<Void, Never>? {
        paste.keyReachedFocus(try key.event(), at: nil) { [unowned self] in toasts.append($0) }
    }

    private func copyPNG() throws {
        pasteboard.clearContents()
        pasteboard.setData(try #require(Self.png?.representation(using: .png, properties: [:])), forType: .png)
    }

    private func copyFile(named name: String, contents: Data?) throws {
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        let file = files.appending(path: name)
        if let contents {
            try contents.write(to: file)
        } else {
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        }
        pasteboard.clearContents()
        pasteboard.writeObjects([file as NSURL])
        pasteboard.addTypes([.png, .tiff], owner: nil)
        pasteboard.setData(try #require(Self.icon?.representation(using: .png, properties: [:])), forType: .png)
        pasteboard.setData(try #require(Self.icon?.tiffRepresentation), forType: .tiff)
    }

    private static let icon = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)

    @Test func onlyAControlVPressIsAnImagePaste() throws {
        #expect(MachineImagePaste.isImagePasteKey(try TypedKey.controlV.event()))
        #expect(!MachineImagePaste.isImagePasteKey(try TypedKey.chord("v", .command, keyCode: 9).event()))
        #expect(!MachineImagePaste.isImagePasteKey(try TypedKey.chord("v", [.control, .shift], keyCode: 9).event()))
        #expect(!MachineImagePaste.isImagePasteKey(try TypedKey.character("v").event()))
        #expect(!MachineImagePaste.isImagePasteKey(try TypedKey.controlV.event(isARepeat: true)))
        #expect(MachineImagePaste.isImagePasteKey(try TypedKey.chord("\u{43C}", .control, keyCode: 9).event()))
        #expect(!MachineImagePaste.isImagePasteKey(try TypedKey.chord("\u{43C}", .control, keyCode: 46).event()))
    }

    @Test func aControlVWithAnImageCopiesItToThePanesMachine_thenSendsTheHeldInput() async throws {
        try copyPNG()
        let png = try #require(pasteboard.data(forType: .png))

        try await #require(try press(paste())).value

        #expect(copies.withLock { $0.map(\.png) } == [png])
        #expect(copies.withLock { $0.map(\.machine) } == ["air"])
        #expect(releases.withLock { $0 } == 1)
        #expect(toasts.isEmpty)
    }

    @Test func aTIFFOnlyImageReachesTheMachineAsPNG() async throws {
        pasteboard.clearContents()
        pasteboard.setData(try #require(Self.png?.tiffRepresentation), forType: .tiff)

        try await #require(try press(paste())).value

        let sent = try #require(copies.withLock { $0.first?.png })
        #expect(sent.starts(with: [0x89, 0x50, 0x4E, 0x47]))
    }

    @Test func textOnTheClipboardHoldsNothingAndCopiesNothing() throws {
        pasteboard.clearContents()
        pasteboard.setString("echo hi", forType: .string)

        #expect(try press(paste()) == nil)

        #expect(holds.isEmpty)
        #expect(copies.withLock { $0.isEmpty })
    }

    @Test func aCopiedImageFileReachesTheMachineAsThatFile_notTheClipboardsImage() async throws {
        let png = try #require(Self.png?.representation(using: .png, properties: [:]))
        try copyFile(named: "CleanShot 2026-12-10.png", contents: png)

        try await #require(try press(paste())).value

        #expect(copies.withLock { $0.map(\.png) } == [png])
        #expect(copies.withLock { $0.map(\.machine) } == ["air"])
        #expect(releases.withLock { $0 } == 1)
        #expect(toasts.isEmpty)
    }

    @Test func aClipboardThatChangesToAFileAfterTheKeypressSaysTheImageDidNotGo() async throws {
        try copyPNG()
        let copy = try #require(try press(paste()))
        try copyFile(named: "notes.txt", contents: Data("hi".utf8))

        await copy.value

        #expect(copies.withLock { $0.isEmpty })
        #expect(toasts == [MachineImagePaste.toast(.notCopied, machine: "air")])
    }

    @Test func aCopiedPNGFileThatDoesNotDecodeSaysSo() async throws {
        try copyFile(named: "truncated.png", contents: Data([0x89, 0x50, 0x4E, 0x47]))

        try await #require(try press(paste())).value

        #expect(copies.withLock { $0.isEmpty })
        #expect(releases.withLock { $0 } == 1)
        #expect(toasts == [MachineImagePaste.toast(.notCopied, machine: "air")])
    }

    @Test(arguments: ["photo.tiff", "mislabeled.png"])
    func aCopiedImageFileInAnotherFormatReachesTheMachineAsPNG(name: String) async throws {
        let tiff = try #require(Self.png?.tiffRepresentation)
        try copyFile(named: name, contents: tiff)

        try await #require(try press(paste())).value

        let sent = try #require(copies.withLock { $0.first?.png })
        #expect(sent.starts(with: [0x89, 0x50, 0x4E, 0x47]))
        #expect(NSBitmapImageRep(data: sent)?.pixelsWide == 2)
    }

    @Test(arguments: [
        ("report.pdf", Data("%PDF-1.4".utf8)), ("notes.txt", Data("hi".utf8)), ("logo.svg", Data("<svg/>".utf8)),
        ("folder", nil),
    ])
    func aCopiedFileThatIsNotAnImageHoldsNothingAndSendsNothing(name: String, contents: Data?) throws {
        try copyFile(named: name, contents: contents)

        #expect(try press(paste()) == nil)

        #expect(holds.isEmpty)
        #expect(copies.withLock { $0.isEmpty })
    }

    @Test func commandVWithAnImageSendsControlV_afterHoldingThePaneForTheCopy() async throws {
        try copyPNG()
        let png = try #require(pasteboard.data(forType: .png))
        let surface = RecordingSurface()
        let clipboard = paste()

        let started = clipboard.paste(into: surface) { [unowned self] in toasts.append($0) }

        let copy = try #require(started)

        #expect(holds.map { $0 === surface.view } == [true])
        #expect(surface.inputs == [.press(Self.controlV)])
        await copy.value
        #expect(copies.withLock { $0.map(\.png) } == [png])
        #expect(releases.withLock { $0 } == 1)
    }

    @Test func commandVWithACopiedImageFileSendsControlV_andCopiesThatFile() async throws {
        let png = try #require(Self.png?.representation(using: .png, properties: [:]))
        try copyFile(named: "CleanShot 2026-12-10.png", contents: png)
        let surface = RecordingSurface()

        let copy = paste().paste(into: surface) { _ in }

        try await #require(copy).value

        #expect(surface.inputs == [.press(Self.controlV)])
        #expect(copies.withLock { $0.map(\.png) } == [png])
    }

    @Test func commandVWithAnImageOnAPaneOfThisMacSendsControlV_andCopiesNothing() throws {
        try copyPNG()
        heldMachine = nil
        let surface = RecordingSurface()

        #expect(paste().paste(into: surface) { _ in } == nil)

        #expect(surface.inputs == [.press(Self.controlV)])
        #expect(copies.withLock { $0.isEmpty })
    }

    @Test func commandVWithACopiedFileThatIsNotAnImagePastesItsEscapedPath() throws {
        try copyFile(named: "My Report.pdf", contents: Data("%PDF-1.4".utf8))
        let surface = RecordingSurface()

        #expect(paste().paste(into: surface) { _ in } == nil)

        #expect(surface.pastes == [files.appending(path: "My Report.pdf").path.replacing(" ", with: "\\ ")])
        #expect(holds.isEmpty)
    }

    @Test func commandVWithTextPastesTheText() throws {
        pasteboard.clearContents()
        pasteboard.setString("echo hi", forType: .string)
        let surface = RecordingSurface()

        #expect(paste().paste(into: surface) { _ in } == nil)

        #expect(surface.inputs == [.paste("echo hi")])
        #expect(holds.isEmpty)
    }

    private static let controlV = TerminalKey(keyCode: 9, modifiers: .control, unshiftedCodepoint: 0x76)

    @Test func aMachineThatIsNotAMacIsToldOnce_thenLeftAlone() async throws {
        try copyPNG()
        let paste = paste { _, _ in throw TerminalServer.PasteboardImageFailure.notAMac }

        let first = try #require(try press(paste))
        let queued = try #require(try press(paste))
        await first.value
        await queued.value
        #expect(try press(paste) == nil)

        #expect(toasts == [MachineImagePaste.toast(.notAMac, machine: "air")])
        #expect(holds.count == 3)
        #expect(releases.withLock { $0 } == 3)
    }

    @Test func aKeyOtherThanControlVHoldsNothing() throws {
        try copyPNG()

        #expect(try press(paste(), .chord("v", .command, keyCode: 9)) == nil)

        #expect(holds.isEmpty)
    }

    @Test func aPaneWithNoMachineToCopyToCopiesNothing() throws {
        try copyPNG()
        heldMachine = nil

        #expect(try press(paste()) == nil)

        #expect(holds.count == 1)
        #expect(copies.withLock { $0.isEmpty })
    }

    @Test func aFailedCopySendsTheHeldInputAndNamesTheMachine() async throws {
        try copyPNG()
        let failing = paste { _, _ in throw TerminalServer.PasteboardImageFailure.refused("no osascript") }

        try await #require(try press(failing)).value

        #expect(releases.withLock { $0 } == 1)
        #expect(toasts == [MachineImagePaste.toast(.notCopied, machine: "air")])
        #expect(toasts.first?.message?.contains("air") == true)
    }

    @Test func anImageOverTheLimitSaysSo() async throws {
        try copyPNG()
        let failing = paste { _, _ in throw TerminalServer.PasteboardImageFailure.tooLarge }

        try await #require(try press(failing)).value

        #expect(releases.withLock { $0 } == 1)
        #expect(toasts == [MachineImagePaste.toast(.tooLarge, machine: "air")])
        #expect(toasts.first?.message?.contains("8 MB") == true)
    }

    @Test func aSecondPasteCopiesOnlyAfterTheFirstHasReleasedItsInput() async throws {
        try copyPNG()
        let (gate, open) = AsyncStream<Void>.makeStream()
        defer { open.finish() }
        let releases = releases
        let started = OSAllocatedUnfairLock<[Int]>(initialState: [])
        let gated = paste { _, _ in
            started.withLock { $0.append(releases.withLock { $0 }) }
            if started.withLock({ $0.count }) == 1 { for await _ in gate {} }
        }

        let first = try #require(try press(gated))
        let second = try #require(try press(gated))
        await waitUntil("the first copy to start") { started.withLock { $0.count } == 1 }
        open.finish()
        await first.value
        await second.value

        #expect(started.withLock { $0 } == [0, 1])
        #expect(releases.withLock { $0 } == 2)
    }

    @Test func aQueuedPasteWhoseClipboardChangedSendsNoImage() async throws {
        try copyPNG()
        let (gate, open) = AsyncStream<Void>.makeStream()
        defer { open.finish() }
        let sent = OSAllocatedUnfairLock(initialState: 0)
        let gated = paste { _, _ in
            if sent.withLock({
                $0 += 1
                return $0
            }) == 1 {
                for await _ in gate {}
            }
        }

        let first = try #require(try press(gated))
        let second = try #require(try press(gated))
        await waitUntil("the first copy to start") { sent.withLock { $0 } == 1 }
        try copyPNG()
        open.finish()
        await first.value
        await second.value

        #expect(sent.withLock { $0 } == 1)
        #expect(releases.withLock { $0 } == 2)
        #expect(toasts == [MachineImagePaste.toast(.notCopied, machine: "air")])
    }

    @Test func aQueuedPastePastItsHoldLimitNeverCopies() async throws {
        try copyPNG()
        let (gate, open) = AsyncStream<Void>.makeStream()
        defer { open.finish() }
        let sent = OSAllocatedUnfairLock(initialState: 0)
        let gated = paste { _, _ in
            if sent.withLock({
                $0 += 1
                return $0
            }) == 1 {
                for await _ in gate {}
            }
        }
        let first = try #require(try press(gated))
        await waitUntil("the first copy to start") { sent.withLock { $0 } == 1 }
        gated.holdLimit = .zero

        let queued = try #require(try press(gated))
        await waitUntil("the queued paste's hold to end") { releases.withLock { $0 } == 1 }
        open.finish()
        await first.value
        await queued.value

        #expect(sent.withLock { $0 } == 1)
        #expect(releases.withLock { $0 } == 2)
    }

    @Test func aCopyPastTheHoldLimitSendsTheHeldInputWithoutWaitingForIt() async throws {
        try copyPNG()
        let (gate, open) = AsyncStream<Void>.makeStream()
        defer { open.finish() }
        let stalled = paste(holdLimit: .zero) { _, _ in for await _ in gate {} }

        let copy = try #require(try press(stalled))

        await waitUntil("the held input to go") { releases.withLock { $0 } == 1 }
        #expect(toasts == [MachineImagePaste.toast(.notCopied, machine: "air")])
        open.finish()
        await copy.value
        #expect(releases.withLock { $0 } == 1)
        #expect(toasts.count == 1)
    }
}
