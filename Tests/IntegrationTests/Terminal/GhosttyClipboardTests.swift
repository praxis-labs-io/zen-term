import AppKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

// ZenTerm confirms every clipboard read a program asks for, and an unanswered read hangs the program.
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

    @Test func anOSC52ReadAnswersTheProgramWithThePasteboardText() async throws {
        let clipboard = "zen-osc52-read"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(clipboard, forType: .string)
        let surface = mount(GhosttySurface())
        surface.start(
            TerminalSurfaceConfig(
                command: "/bin/sh",
                args: [
                    "-c",
                    "stty -echo -icanon min 0 time 10; printf '\\033]52;c;?\\007'; "
                        + "r=$(dd bs=1 count=512 2>/dev/null); "
                        + "printf 'GOT:%s:END\\n' \"$(printf '%s' \"$r\" | tr '\\033\\007' '<>')\"; sleep 100",
                ]))
        try requireStarted(surface)

        await waitUntil("the program's answer", timeout: .seconds(10)) {
            surface.text(lastLines: 100)?.contains(":END") == true
        }
        let screen = surface.text(lastLines: 100) ?? ""

        let encoded = Data(clipboard.utf8).base64EncodedString()
        let tookInput = surface.hasTakenInput
        #expect(screen.contains("GOT:<]52;c;\(encoded)<"), "\(screen)")
        #expect(tookInput)
    }
}
