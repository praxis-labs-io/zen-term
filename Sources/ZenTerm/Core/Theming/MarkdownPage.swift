import AppLog
import PageKit

// The Markdown renderer a web pane runs, its stylesheet built on the page theme's base.
enum MarkdownPage {
    static let renderer: PageMarkdown? = {
        func read(_ name: String, _ type: String) -> String? { PageTheme.resource(name, type, in: "markdown") }
        guard let parser = read("markdown-it.min", "js"), let highlighter = read("prism.min", "js"),
            let renderer = read("markdown", "js"), let stylesheet = read("markdown", "css"), let base = PageTheme.base
        else {
            Log.warning("the Markdown renderer is missing from the app's resources", category: .surface)
            return nil
        }
        return PageMarkdown(
            parser: parser, highlighter: highlighter, renderer: renderer, stylesheet: base + "\n" + stylesheet)
    }()
}
