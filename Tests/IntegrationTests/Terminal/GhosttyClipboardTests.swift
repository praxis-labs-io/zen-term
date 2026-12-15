import AppKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

// ZenTerm denies every clipboard read a program asks for, and answers it, since an unanswered read hangs the program.
@MainActor
@Suite(.serialized, .leakChecked)
final class GhosttyClipboardTests: SurfaceHostSuite {
    private let savedClipboard: [NSPasteboardItem] = (NSPasteboard.general.pasteboardItems ?? []).map { item in
        let copy = NSPasteboardItem()
        for type in item.types {
            if let data = item.data(forType: type) { copy.setData(data, forType: type) }
        }
        return copy
    }

    isolated deinit {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(savedClipboard)
    }

    private static let emptyOSC52Reply = "\u{1b}]52;c;\u{1b}\\"

    @Test func anOSC52ReadOfTextIsAnsweredWithEmptyText() async throws {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("zen-osc52-secret", forType: .string)

        let reply = try await reply(to: "\\033]52;c;?\\007", bytes: Self.emptyOSC52Reply.utf8.count)

        #expect(reply == "<]52;c;<\\", "\(reply)")
    }

    @Test func anOSC52ReadOfAnImageIsAnsweredWithEmptyText() async throws {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(Data([0x89, 0x50, 0x4E, 0x47]), forType: .png)

        let reply = try await reply(to: "\\033]52;c;?\\007", bytes: Self.emptyOSC52Reply.utf8.count)

        #expect(reply == "<]52;c;<\\", "\(reply)")
    }

    @Test func aKittyClipboardReadIsDeniedWithEPERM() async throws {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("zen-osc5522-secret", forType: .string)
        let denial = "\u{1b}]5522;type=read:status=EPERM\u{07}"
        let mime = Data("text/plain".utf8).base64EncodedString()

        let reply = try await reply(to: "\\033]5522;type=read;\(mime)\\007", bytes: denial.utf8.count)

        #expect(reply == "<]5522;type=read:status=EPERM>", "\(reply)")
    }

    @Test func aKittyClipboardListingNamesNoType() async throws {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("zen-osc5522-secret", forType: .string)
        let listing = ["OK", "DATA:mime=Lg==", "DONE"].map { "\u{1b}]5522;type=read:status=\($0)\u{07}" }.joined()
        let list = Data(".".utf8).base64EncodedString()

        let reply = try await reply(to: "\\033]5522;type=read;\(list)\\007", bytes: listing.utf8.count)

        #expect(
            reply
                == listing.replacingOccurrences(of: "\u{1b}", with: "<").replacingOccurrences(of: "\u{07}", with: ">"),
            "\(reply)")
    }

    @Test func anOSC52WriteSetsThePasteboard() async throws {
        NSPasteboard.general.clearContents()
        let copied = "zen-osc52-write"
        let encoded = Data(copied.utf8).base64EncodedString()
        let surface = mount(GhosttySurface())
        surface.start(
            TerminalSurfaceConfig(
                command: "/bin/sh",
                args: ["-c", "printf '\\033]52;c;\(encoded)\\007'; printf 'SENT\\n'; sleep 100"]))
        try requireStarted(surface)

        await waitUntil("the program's write", timeout: .seconds(10)) {
            NSPasteboard.general.string(forType: .string) == copied
        }

        #expect(NSPasteboard.general.string(forType: .string) == copied)
    }

    // Reads the program's first `bytes` bytes of reply, with ESC shown as `<` and BEL as `>`.
    private func reply(to request: String, bytes: Int) async throws -> String {
        let surface = mount(GhosttySurface())
        surface.start(
            TerminalSurfaceConfig(
                command: "/bin/sh",
                args: [
                    "-c",
                    "stty -echo -icanon min 1 time 0; printf '\(request)'; "
                        + "r=$(dd bs=1 count=\(bytes) 2>/dev/null); "
                        + "printf 'GOT:%s:END\\n' \"$(printf '%s' \"$r\" | tr '\\033\\007' '<>')\"; sleep 100",
                ]))
        try requireStarted(surface)

        await waitUntil("the program's answer", timeout: .seconds(5)) {
            surface.text(lastLines: 100)?.contains(":END") == true
        }
        let screen = surface.text(lastLines: 100) ?? ""
        #expect(!surface.hasTakenInput, "a program's own clipboard read is not a person's input")
        guard let start = screen.range(of: "GOT:"),
            let end = screen.range(of: ":END", range: start.upperBound..<screen.endIndex)
        else { return "no reply: \(screen)" }
        return String(screen[start.upperBound..<end.lowerBound])
    }
}
