import AppKit
import XCTest

@testable import ServerKit
@testable import TerminalKit

// What a pane started through `TerminalServer` shows and reports before and as its terminal attaches.
final class TerminalServerStartTests: ServedSurfaceTestCase {
    @MainActor
    func test_outputFromBeforeTheAttachReachesTheScrollback() async throws {
        let (surface, _) = try await served("seq 1 300; printf 'zen-%s\\n' started; exec sleep 100")
        let printed = await waitFor { surface.text(lastLines: 400)?.contains("zen-started") == true }
        XCTAssertTrue(printed, "the program's last line never showed")

        let lines = (surface.text(lastLines: 400) ?? "").split(separator: "\n").map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        XCTAssertTrue(lines.contains("1"), "the first lines never reached the scrollback")
    }

    @MainActor
    func test_aPromptDrawnBeforeThePaneFirstResizes_staysOnScreen() async throws {
        let prompt = "printf '\\r\\033]133;A\\007zen-prompt \\033]133;B\\007'"
        let (surface, _) = try await served(
            "trap \"\(prompt)\" WINCH; \(prompt); while :; do sleep 1 & wait; done")
        let drawn = await waitFor { surface.activeScreenText?.contains("zen-prompt") == true }
        XCTAssertTrue(drawn, "the prompt never showed")
        try await Task.sleep(nanoseconds: 500_000_000)

        XCTAssertTrue(
            surface.activeScreenText?.contains("zen-prompt") == true, "the pane's own resize cleared the prompt")
    }

    @MainActor
    func test_aTerminalAddressArrivingLater_signalsThatAddressesChanged() async throws {
        let server = root.terminalServer()
        self.server = server
        var changes = 0
        server.onAddressesChanged = { changes += 1 }
        let surface = mountedSurface(delegate: nil)

        server.start(
            surface, TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", "exec sleep 100"]),
            labels: ["owner": tag])

        let known = await waitFor { server.address(of: surface) != nil }
        XCTAssertTrue(known, "the surface never learned its terminal's address")
        XCTAssertGreaterThan(changes, 0, "the address arrived without a signal")
    }
}
