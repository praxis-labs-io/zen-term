import AppKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

// What a pane started through `TerminalServer` shows and reports before and as its terminal attaches.
@MainActor
@Suite(.leakChecked, .serialized, ServedSurfaceSuite.prerequisites, .testServer)
final class TerminalServerStartTests: ServedSurfaceSuite {
    @Test func outputFromBeforeTheAttachReachesTheScrollback() async throws {
        let (surface, _) = try await served("seq 1 300; printf 'zen-%s\\n' started; exec sleep 100")
        await waitUntil("the program's last line", timeout: Self.serverTimeout) {
            surface.text(lastLines: 400)?.contains("zen-started") == true
        }

        let lines = (surface.text(lastLines: 400) ?? "").split(separator: "\n").map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        #expect(lines.contains("1"), "the first lines never reached the scrollback")
    }
}

private final class TitleSpy: TerminalSurfaceDelegate {
    var titles: [String] = []

    func surface(_ s: TerminalSurface, titleDidChange title: String) { titles.append(title) }
}
