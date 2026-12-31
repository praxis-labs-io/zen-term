import Foundation
import TerminalKit
import ZenTermCore

// The theme a served page or a rendered Markdown file reads as `--zen-*` variables, and the base stylesheet built on
// them that a page opts into and the Markdown stylesheet extends. The file stylesheet is for a file shown on its own.
enum PageTheme {
    nonisolated static let base: String? = resource("base", "css", in: "page")
    nonisolated static let file: String? = resource("file", "css", in: "page")

    nonisolated static func resource(_ name: String, _ type: String, in folder: String) -> String? {
        guard
            let url = ZenTermResources.bundle.url(
                forResource: name, withExtension: type, subdirectory: "Resources/\(folder)")
        else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    static func variables(_ theme: AppTheme = Theme.current) -> [String: String] {
        let terminal = theme.terminal
        let facts = PageThemeFacts(
            background: terminal.background.hex, foreground: terminal.foreground.hex,
            palette: terminal.ansi.map(\.hex), accent: theme.chrome.accentSlot, fontName: terminal.fontName,
            fontSize: Double(terminal.fontSize))
        return pageTheme(facts: facts) ?? [:]
    }
}
