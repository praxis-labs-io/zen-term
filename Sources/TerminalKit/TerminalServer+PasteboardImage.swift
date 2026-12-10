import AppKit
import ServerKit

extension TerminalServer {
    /// Why an image did not become another machine's pasteboard.
    public enum PasteboardImageFailure: Error, Equatable {
        /// Over `maxPasteboardImageBytes`, which `machine.exec` takes as stdin at most.
        case tooLarge
        /// The machine has no `osascript`, so it is not a Mac.
        case notAMac
        /// The program ran past its time.
        case timedOut
        /// The program failed there, with what it wrote to stderr.
        case refused(String)
    }

    // The server's refusal for a program that machine does not have.
    nonisolated static let spawnFailed = "spawn_failed"

    /// The largest PNG `setPasteboardImage` sends.
    public nonisolated static let maxPasteboardImageBytes = 8 << 20

    // Reads the image from stdin, so nothing is installed or written to disk on that machine.
    nonisolated static let pasteboardImageScript = """
        ObjC.import('AppKit');
        function run(argv) {
          const image = $.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile;
          const pasteboard = argv.length ? $.NSPasteboard.pasteboardWithName(argv[0]) : $.NSPasteboard.generalPasteboard;
          pasteboard.clearContents;
          if (!pasteboard.setDataForType(image, $.NSPasteboardTypePNG)) throw new Error('the pasteboard refused it');
        }
        """

    /// Holds the input of the pane whose view is or holds `responder` while it runs on another machine over a
    /// connected link. Nil, holding nothing, for a pane on this Mac, an offline or reconnecting one, or no pane.
    public func holdInput(ofPaneAt responder: NSResponder?) -> HeldPaneInput? {
        guard let link = connectedRemoteLink(at: responder), let machine = link.connectedMachine else { return nil }
        let hold = link.holdInput()
        return HeldPaneInput(machine: machine) { link.releaseInput(hold) }
    }

    /// The server address of the pane whose view is or holds `responder` while it runs on another machine over a
    /// connected link. Nil for a pane on this Mac, an offline or reconnecting one, or no pane.
    public func remoteAddress(ofPaneAt responder: NSResponder?) -> String? {
        connectedRemoteLink(at: responder)?.address
    }

    private func connectedRemoteLink(at responder: NSResponder?) -> ServerTerminalLink? {
        guard let view = responder as? NSView,
            let link = links.values.first(where: { $0.surface.map { view.isDescendant(of: $0.view) } ?? false }),
            link.connectedMachine != nil
        else { return nil }
        return link
    }

    /// Makes `png` the general pasteboard of the Mac named `machine`, ended after `timeout` seconds. Throws
    /// `PasteboardImageFailure`, or the server's error when it cannot reach that machine.
    public nonisolated func setPasteboardImage(_ png: Data, on machine: String, timeout: TimeInterval) async throws {
        try await setPasteboardImage(png, on: machine, pasteboardNamed: nil, timeout: timeout)
    }

    // A named pasteboard lets a test run the script without touching the clipboard.
    nonisolated func setPasteboardImage(
        _ png: Data, on machine: String?, pasteboardNamed name: String?, timeout: TimeInterval
    ) async throws {
        guard png.count <= Self.maxPasteboardImageBytes else { throw PasteboardImageFailure.tooLarge }
        let argv = ["osascript", "-l", "JavaScript", "-e", Self.pasteboardImageScript] + (name.map { [$0] } ?? [])
        let result: MachineExecResult
        do {
            result = try await exec(argv, in: nil, on: machine, input: png, timeout: timeout)
        } catch ServerError.refused(kind: Self.spawnFailed, _, _) {
            throw PasteboardImageFailure.notAMac
        }
        guard !result.timedOut else { throw PasteboardImageFailure.timedOut }
        guard result.code == 0 else {
            throw PasteboardImageFailure.refused(String(decoding: result.stderr, as: UTF8.self))
        }
    }
}
