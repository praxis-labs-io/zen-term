import AppKit
import ControlProtocol
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

// `zen pane keys` names a key, and the program has to get the bytes that key's keystroke sends.
@MainActor
@Suite(.serialized, .leakChecked)
final class PaneKeyPressTests: SurfaceHostSuite {
    init() {
        super.init()
        KeyboardLayout.layoutOverrideForTesting = { _ in [0: "a", 8: "c", 49: " "] }
    }

    isolated deinit {
        KeyboardLayout.layoutOverrideForTesting = nil
    }

    private func bytes(of surface: TerminalSurface) -> [String] {
        let lines = surface.text(lastLines: 10_000)?.components(separatedBy: "\n") ?? []
        return lines.drop { $0 != "READY" }.dropFirst().flatMap { $0.split(separator: " ").map(String.init) }
    }

    @Test func namedKeysReachTheProgramAsTheBytesTheirKeystrokesSend() async throws {
        let surface = mount(TerminalSurfaceFactory.make())
        let script = "stty raw -echo; echo READY; while :; do dd bs=1 count=1 2>/dev/null | od -An -tx1; done"
        surface.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", script]))
        try requireStarted(surface)
        await waitUntil("the echo to start", timeout: .seconds(10)) {
            surface.text(lastLines: 10_000)?.components(separatedBy: "\n").contains("READY") == true
        }
        let pressed: [(String, [String])] = [
            ("enter", ["0d"]), ("escape", ["1b"]), ("up", ["1b", "5b", "41"]), ("down", ["1b", "5b", "42"]),
            ("left", ["1b", "5b", "44"]), ("right", ["1b", "5b", "43"]), ("ctrl-c", ["03"]), ("ctrl-a", ["01"]),
            ("tab", ["09"]), ("shift-tab", ["1b", "5b", "5a"]), ("backspace", ["7f"]), ("space", ["20"]),
            ("home", ["1b", "5b", "48"]), ("end", ["1b", "5b", "46"]), ("pageup", ["1b", "5b", "35", "7e"]),
            ("pagedown", ["1b", "5b", "36", "7e"]),
        ]
        for (name, _) in pressed {
            let key = try #require(PaneKey(name: name).flatMap(TerminalKey.init(paneKey:)), "\(name)")
            surface.press(key)
        }

        let expected = pressed.flatMap(\.1)
        await waitUntil("every key's bytes", timeout: .seconds(10)) { self.bytes(of: surface).count >= expected.count }

        let echoed = bytes(of: surface)
        #expect(echoed == expected)
    }
}
