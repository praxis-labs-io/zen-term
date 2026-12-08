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

    @Test func aPromptDrawnBeforeThePaneFirstResizes_staysOnScreen() async throws {
        let prompt = "printf '\\r\\033]133;A\\007zen-prompt \\033]133;B\\007'"
        let resized = "printf '\\033]2;zen-resized\\007'"
        let titles = TitleSpy()
        let (surface, _) = try await served(
            "trap \"\(prompt); \(resized)\" WINCH; \(prompt); "
                + "[ \"$(stty size | cut -d' ' -f2)\" != 80 ] && \(resized); while :; do sleep 1 & wait; done",
            delegate: titles)
        await waitUntil("the program to redraw its prompt at the pane's size", timeout: Self.serverTimeout) {
            titles.titles.contains("zen-resized")
        }

        #expect(surface.activeScreenText?.contains("zen-prompt") == true, "the pane's own resize cleared the prompt")
    }

    @Test func aTerminalAddressArrivingLater_signalsThatAddressesChanged() async throws {
        let server = terminalServer()
        var changes = 0
        server.onAddressesChanged = { changes += 1 }
        let surface = mountedSurface(delegate: nil)

        server.start(
            surface, TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", "exec sleep 100"]),
            labels: ["owner": tag])

        await waitUntil("the surface to learn its terminal's address", timeout: Self.serverTimeout) {
            server.address(of: surface) != nil
        }
        #expect(changes > 0, "the address arrived without a signal")
    }
}

private final class TitleSpy: TerminalSurfaceDelegate {
    var titles: [String] = []

    func surface(_ s: TerminalSurface, titleDidChange title: String) { titles.append(title) }
}
