import WebKit
import ZenTermCore

// Sets the theme's `--zen-*` variables, and the base or file stylesheet a page takes, from a content world of its own.
// The script is the core's, which both apps run.
enum PageThemeScript {
    static let world = WKContentWorld.world(name: "theme")

    static let applies = "if (globalThis.zenTheme) zenTheme.apply(values);"

    // Defines `zenDocument`, which says what a document shows, for each script that asks.
    static let documents = pageScriptSource(file: .documents)

    private static let theme = pageScriptSource(file: .theme)

    // `when` says which documents take the theme: every one a served folder answers, or only rendered Markdown.
    static func userScript(
        theme: [String: String], base: String?, file: String? = nil, when: PageThemeWhen = .always
    ) -> WKUserScript {
        let setup: [String: Any] = [
            "theme": theme, "base": base ?? "", "file": file ?? "",
            "when": when == .rendersMarkdown ? "markdown" : "always",
        ]
        let json = (try? JSONSerialization.data(withJSONObject: setup)).flatMap { String(data: $0, encoding: .utf8) }
        let source = "globalThis.zenThemeSetup = \(json ?? "null");\n\(documents)\n\(Self.theme)"
        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world)
    }
}
