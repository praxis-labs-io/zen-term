import GhosttyKit
import XCTest
import ZenTermCore

@testable import TerminalKit

final class GhosttyConfigDiagnosticsTests: XCTestCase {
    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        _ = GhosttyApp.shared(theme: nil, behavior: nil)
    }

    func test_unknownKey_producesDiagnosticNamingIt() throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        let path = NSTemporaryDirectory() + "zenterm-diagnostics-test-bogus-\(pid)"
        try "definitely-not-a-ghostty-key = 1\n".write(toFile: path, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(atPath: path) }

        let cfg = try XCTUnwrap(ghostty_config_new())
        defer { ghostty_config_free(cfg) }
        ghostty_config_load_file(cfg, path)
        ghostty_config_finalize(cfg)

        let diagnostics = GhosttyApp.diagnostics(of: cfg)
        XCTAssertFalse(diagnostics.isEmpty)
        XCTAssertTrue(
            diagnostics.contains { $0.contains("definitely-not-a-ghostty-key") },
            "diagnostics did not name the unknown key: \(diagnostics)")
    }

    func test_generatedConfig_producesNoDiagnostics() throws {
        let theme = TerminalTheme(
            fontName: "Menlo",
            fontSize: 13,
            colors: readTheme(text: nil, accent: nil).theme.terminal
        )
        let behavior = TerminalBehavior(
            cursorStyle: .bar, cursorBlink: false, cursorThickness: 4, optionAsAlt: false,
            backgroundAlpha: 0.7)
        let path = try XCTUnwrap(
            GhosttyConfigWriter.writeConfig(
                for: theme, behavior: behavior, variant: "diagnostics-test", fontSize: 15))

        let cfg = try XCTUnwrap(ghostty_config_new())
        defer { ghostty_config_free(cfg) }
        ghostty_config_load_file(cfg, path)
        ghostty_config_finalize(cfg)

        XCTAssertEqual(
            GhosttyApp.diagnostics(of: cfg), [],
            "the generated config is ours line for line; a diagnostic means GhosttyConfigWriter "
                + "emits a key this libghostty pin does not understand")
    }
}
