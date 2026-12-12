import Foundation

/// Turns what a person or agent types into the URL a web pane loads.
public enum PageAddress {
    /// The search a query that names no page runs, with `%s` where the query goes.
    public static let searchTemplate = "https://duckduckgo.com/?q=%s"

    /// A URL with a scheme, a file that exists, a host, or else a search. Loopback hosts take http, others https.
    /// A relative file path resolves against `folder`.
    public static func url(from text: String, folder: URL? = nil) -> URL? {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return nil }
        if let file = existingFile(typed, folder: folder) { return file }
        if let url = URL(string: typed), let scheme = url.scheme?.lowercased(),
            ["http", "https", "file", "about"].contains(scheme)
        {
            return url
        }
        if !typed.contains(" "), let host = host(of: typed) {
            return URL(string: (isLoopback(host) ? "http://" : "https://") + typed)
        }
        return search(typed)
    }

    public static func search(_ query: String) -> URL? {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(["&", "+", "="]))
        return encoded.flatMap { URL(string: searchTemplate.replacingOccurrences(of: "%s", with: $0)) }
    }

    public static func isLoopback(_ host: String) -> Bool {
        let host = host.lowercased()
        return host == "localhost" || host.hasSuffix(".localhost") || host == "127.0.0.1" || host == "[::1]"
            || host == "0.0.0.0"
    }

    private static func existingFile(_ typed: String, folder: URL?) -> URL? {
        guard
            typed.hasPrefix("/") || typed.hasPrefix("~") || typed.hasPrefix(".") || typed.contains("/")
                || typed.hasSuffix(".html") || typed.hasSuffix(".htm")
        else { return nil }
        let expanded = (typed as NSString).expandingTildeInPath
        let url =
            expanded.hasPrefix("/")
            ? URL(fileURLWithPath: expanded) : URL(fileURLWithPath: expanded, relativeTo: folder)
        return FileManager.default.fileExists(atPath: url.path) ? url.standardizedFileURL : nil
    }

    private static func host(of typed: String) -> String? {
        let hostAndPort = typed.split(separator: "/", maxSplits: 1).first.map(String.init) ?? typed
        let host = hostAndPort.split(separator: ":").first.map(String.init) ?? hostAndPort
        if isLoopback(host) { return host }
        let labels = host.split(separator: ".")
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }),
            host.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." })
        else { return nil }
        return host
    }
}
