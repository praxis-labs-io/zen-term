import AppLog
import PageKit

// The Markdown renderer a web pane runs, its stylesheet built on the page theme's base.
enum MarkdownPage {
    static let renderer: PageMarkdown? = {
        guard let parser = read("markdown-it.min", "js"), let highlighter = read("prism.min", "js"),
            let renderer = read("markdown", "js"), let stylesheet = read("markdown", "css"), let base = PageTheme.base
        else {
            Log.warning("the Markdown renderer is missing from the app's resources", category: .surface)
            return nil
        }
        return PageMarkdown(
            parser: parser, highlighter: highlighter, renderer: renderer, stylesheet: base + "\n" + stylesheet,
            mermaid: mermaid)
    }()

    private nonisolated static func read(_ name: String, _ type: String) -> String? {
        PageTheme.resource(name, type, in: "markdown")
    }

    // Over 5 MB, so it is read off the main thread.
    @concurrent private nonisolated static func mermaid() async -> String? {
        guard let source = read("mermaid.min", "js") else {
            Log.warning("Mermaid is missing from the app's resources", category: .surface)
            return nil
        }
        return source
    }
}
