import AgentSetup
import AppLog
import PageKit

// The Markdown renderer a page runs, its stylesheet built on the theme's base.
enum MarkdownPage {
    nonisolated static let renderer: PageMarkdown? = {
        guard let parser = read("markdown-it.min.js"), let highlighter = read("prism.min.js"),
            let renderer = read("markdown.js"), let stylesheet = read("markdown.css"), let base = PageTheme.base
        else {
            Log.warning("the Markdown renderer is missing from the app's resources", category: .surface)
            return nil
        }
        return PageMarkdown(
            parser: parser, highlighter: highlighter, renderer: renderer, stylesheet: base + "\n" + stylesheet,
            mermaid: mermaid)
    }()

    // Numbers and colors a text file, with the highlighter and token colors a Markdown file's code takes.
    nonisolated static let code: PageCode? = {
        guard let highlighter = read("prism.min.js"), let tokens = read("markdown.css"),
            let renderer = PageTheme.resource("code", "js", in: "page"),
            let stylesheet = PageTheme.resource("code", "css", in: "page")
        else {
            Log.warning("the text file renderer is missing from the app's resources", category: .surface)
            return nil
        }
        return PageCode(highlighter: highlighter, renderer: renderer, stylesheet: tokens + "\n" + stylesheet)
    }()

    // The AgentSetup bundle sits beside the app's own in a packaged app, a bin/run build and a test run.
    private nonisolated static func read(_ file: String) -> String? {
        MarkdownRendererFiles.text(file, bundleIn: ZenTermResources.bundle.bundleURL.deletingLastPathComponent())
    }

    // Over 5 MB, so it is read off the main thread.
    @concurrent private nonisolated static func mermaid() async -> String? {
        guard let source = read("mermaid.min.js") else {
            Log.warning("Mermaid is missing from the app's resources", category: .surface)
            return nil
        }
        return source
    }
}
