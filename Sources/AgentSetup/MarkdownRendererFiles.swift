import Foundation

/// The Markdown renderer the app runs in a page and `zen page new` copies beside a spec: one copy for both.
public enum MarkdownRendererFiles {
    /// The text of one renderer file, such as `markdown.js`, from the AgentSetup bundle in `folder`, nil when it has none.
    public static func text(_ file: String, bundleIn folder: URL) -> String? {
        let bundle = folder.appendingPathComponent("\(BundledAgentFiles.bundleName).bundle")
        guard let resources = Bundle(url: bundle)?.resourceURL else { return nil }
        let path = "\(PageTemplate.resourceFolder)/\(PageTemplate.rendererFolder)/\(file)"
        return try? String(contentsOf: resources.appendingPathComponent(path), encoding: .utf8)
    }
}
