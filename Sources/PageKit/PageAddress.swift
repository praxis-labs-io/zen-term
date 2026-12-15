import ControlProtocol
import Foundation

/// Turns what a person or agent types into the URL a web pane loads.
public enum PageAddress {
    /// The search a query that names no page runs, with `%s` where the query goes.
    public static let searchTemplate = "https://duckduckgo.com/?q=%s"

    /// Why typed text names no page to load. `message` is the reason as a person reads it.
    public enum Refusal: Error, Equatable {
        case empty
        case controlCharacter
        case noHost
        case homeOnAnotherMachine
        case unresolvedFile(String)

        public var message: String {
            switch self {
            case .empty: return "The address is empty."
            case .controlCharacter: return "An address can't hold a line break, a tab or another control character."
            case .noHost: return "A web address needs a host, such as localhost:3000."
            case .homeOnAnotherMachine: return "A path on another machine can't start with ~. Give its full path."
            case .unresolvedFile(let path): return "No file at \(path)."
            }
        }
    }

    /// A URL with a scheme, a file that exists, a host, or else a search. Loopback hosts take http, others https.
    /// A relative file path resolves against `folder`. With `local` false the files are on another machine, so text
    /// shaped like a path names a file there, unchecked. Throws when the text names nothing to load.
    public static func url(
        from text: String, folder: URL? = nil, local: Bool = true, requiringFile: Bool = false
    ) throws(Refusal) -> URL {
        if let page = try page(from: text, folder: folder, local: local) { return page }
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if requiringFile, PagePath.isPathShaped(typed) { throw .unresolvedFile(typed) }
        guard let url = search(typed) else { throw .empty }
        return url
    }

    /// The page `text` names, as `url(from:folder:)` reads it, or nil when it names none and would run a search.
    public static func page(from text: String, folder: URL? = nil, local: Bool = true) throws(Refusal) -> URL? {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { throw .empty }
        guard !typed.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw .controlCharacter
        }
        if local, let file = existingFile(typed, folder: folder) { return file }
        if !local, let file = try remoteFile(typed, folder: folder) { return file }
        if let url = URL(string: typed), let scheme = url.scheme?.lowercased(),
            ["http", "https", "file"].contains(scheme)
        {
            guard scheme == "file" || url.host(percentEncoded: false)?.isEmpty == false else { throw .noHost }
            return url
        }
        if !typed.contains(" "), let host = host(of: typed),
            let url = URL(string: (isLoopback(host) ? "http://" : "https://") + typed)
        {
            return url
        }
        return nil
    }

    public static func search(_ query: String) -> URL? {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(["&", "+", "="]))
        return encoded.flatMap { URL(string: searchTemplate.replacingOccurrences(of: "%s", with: $0)) }
    }

    public static func isLoopback(_ host: String) -> Bool {
        let host = host.lowercased()
        return host == "localhost" || host.hasSuffix(".localhost") || host == "127.0.0.1" || host == "[::1]"
            || host == "::1"
            || host == "0.0.0.0"
    }

    /// Whether `url` is http to a loopback host: a page on another machine reaches it through a forward.
    public static func isLoopback(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
            let host = url.host(percentEncoded: false)
        else { return false }
        return isLoopback(host)
    }

    // WebKit reports a navigation in this form, so the app's own load matches what the delegate sees.
    static func webKitForm(of url: URL) -> URL {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: true)
        else { return url }
        parts.scheme = scheme
        parts.percentEncodedHost = parts.percentEncodedHost?.lowercased()
        if parts.port == (scheme == "https" ? 443 : 80) { parts.port = nil }
        if parts.percentEncodedPath.isEmpty { parts.percentEncodedPath = "/" }
        return parts.url ?? url
    }

    private static func existingFile(_ typed: String, folder: URL?) -> URL? {
        guard !typed.contains("://") else { return nil }
        let expanded = (typed as NSString).expandingTildeInPath
        let url =
            expanded.hasPrefix("/")
            ? URL(fileURLWithPath: expanded) : URL(fileURLWithPath: expanded, relativeTo: folder)
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && !isFolder.boolValue
            ? url.standardizedFileURL : nil
    }

    private static func remoteFile(_ typed: String, folder: URL?) throws(Refusal) -> URL? {
        guard PagePath.isPathShaped(typed) else { return nil }
        if typed.hasPrefix("~") { throw .homeOnAnotherMachine }
        if typed.hasPrefix("/") { return URL(fileURLWithPath: typed).standardizedFileURL }
        guard let folder else { return nil }
        return URL(fileURLWithPath: typed, relativeTo: URL(fileURLWithPath: folder.path, isDirectory: true))
            .standardizedFileURL
    }

    private static func host(of typed: String) -> String? {
        let hostAndPort = typed.split(separator: "/", maxSplits: 1).first.map(String.init) ?? typed
        let host =
            hostAndPort.hasPrefix("[")
            ? hostAndPort.firstIndex(of: "]").map { String(hostAndPort[...$0]) } ?? hostAndPort
            : hostAndPort.split(separator: ":").first.map(String.init) ?? hostAndPort
        if isLoopback(host) { return host }
        let labels = host.split(separator: ".")
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }),
            host.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." })
        else { return nil }
        return host
    }
}
