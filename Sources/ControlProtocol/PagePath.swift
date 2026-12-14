import Foundation

/// How `page.open` and `page.navigate` tell a file path from a web address or a search.
public enum PagePath {
    /// Whether `address` is shaped like a file path: it starts with `/`, `./`, `../` or `~`, or names an HTML file and
    /// no host. Such an address names a file, so a missing one is refused rather than searched for.
    public static func isPathShaped(_ address: String) -> Bool {
        guard !address.contains("://") else { return false }
        let first = address.split(separator: "/", maxSplits: 1).first.map(String.init) ?? address
        let namesHost =
            address.contains("/") && (first.contains(":") || first.contains(".") || first.lowercased() == "localhost")
        return ["/", "./", "../", "~"].contains { address.hasPrefix($0) }
            || (!namesHost && [".html", ".htm"].contains { address.lowercased().hasSuffix($0) })
    }
}
