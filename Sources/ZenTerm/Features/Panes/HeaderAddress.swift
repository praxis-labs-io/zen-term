import Foundation
import PageKit

// What a web pane's address field holds: the full address it edits, and the short form it shows at rest.
struct HeaderAddress: Equatable {
    enum Glyph: Equatable {
        case secure, loopback

        var symbol: String {
            switch self {
            case .secure: return "lock.fill"
            case .loopback: return "server.rack"
            }
        }
    }

    enum Badge: String, Equatable {
        case temporary = "Temp"
        case notSecure = "Not Secure"
    }

    var full: String
    var folder = ""
    var name = ""
    var detail = ""
    var glyph: Glyph?
    var badge: Badge?

    var shown: String { folder + name + detail }

    nonisolated static let temporaryFolders = ["/tmp", "/private/tmp", "/var/folders", "/private/var/folders"]
    static let loopbackHosts: Set = ["127.0.0.1", "::1", "[::1]"]

    static func of(
        _ url: URL?, file: URL?, workspace: URL?,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> HeaderAddress {
        if let file { return Self.file(file, workspace: workspace, home: home) }
        guard let url else { return HeaderAddress(full: "") }
        return site(url)
    }

    static func site(_ url: URL) -> HeaderAddress {
        let full = url.absoluteString
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
            let host = url.host(percentEncoded: false), let marker = full.range(of: "://")
        else { return HeaderAddress(full: full, name: full) }
        let afterScheme = full[marker.upperBound...]
        let authorityEnd = afterScheme.firstIndex { "/?#".contains($0) } ?? afterScheme.endIndex
        var detail = String(afterScheme[authorityEnd...])
        if detail == "/" { detail = "" }
        let loopback = PageAddress.isLoopback(host)
        var shownHost = loopbackHosts.contains(host) ? "localhost" : host
        if shownHost.lowercased().hasPrefix("www.") { shownHost.removeFirst(4) }
        let name = shownHost + (url.port.map { ":\($0)" } ?? "")
        if loopback { return HeaderAddress(full: full, name: name, detail: detail, glyph: .loopback) }
        if scheme == "https" { return HeaderAddress(full: full, name: name, detail: detail, glyph: .secure) }
        return HeaderAddress(full: full, name: name, detail: detail, badge: .notSecure)
    }

    static func file(_ file: URL, workspace: URL?, home: URL) -> HeaderAddress {
        let path = file.standardizedFileURL.path
        let name = (path as NSString).lastPathComponent
        let parent = (path as NSString).deletingLastPathComponent
        if let workspace, let inside = subfolder(parent, under: workspace.standardizedFileURL.path) {
            return HeaderAddress(full: path, folder: inside, name: name)
        }
        if isTemporary(file) {
            return HeaderAddress(full: path, name: name, badge: .temporary)
        }
        if let underHome = subfolder(parent, under: home.standardizedFileURL.path) {
            return HeaderAddress(full: path, folder: "~/" + underHome, name: name)
        }
        return HeaderAddress(full: path, folder: parent == "/" ? "/" : parent + "/", name: name)
    }

    nonisolated static func isTemporary(_ file: URL) -> Bool {
        let parent = (file.standardizedFileURL.path as NSString).deletingLastPathComponent
        return temporaryFolders.contains { subfolder(parent, under: $0) != nil }
    }

    private nonisolated static func subfolder(_ folder: String, under root: String) -> String? {
        let root = root.hasSuffix("/") ? String(root.dropLast()) : root
        if folder == root { return "" }
        guard folder.hasPrefix(root + "/") else { return nil }
        return String(folder.dropFirst(root.count + 1)) + "/"
    }

    func fitted(within width: CGFloat, measure: (String) -> CGFloat) -> HeaderAddress {
        guard measure(shown) > width else { return self }
        let (lead, folders) = Self.split(folder)
        guard !folders.isEmpty else { return self }
        var fitted = self
        fitted.folder = lead + "…/"
        if measure(fitted.shown) > width { fitted.folder = "" }
        guard folders.count > 1, measure(Self.collapsed(lead, folders, keepingLast: 0) + name) <= width else {
            return fitted
        }
        var kept = 0
        while kept < folders.count - 1 {
            let longer = Self.collapsed(lead, folders, keepingLast: kept + 1)
            guard measure(longer + name) <= width else { break }
            kept += 1
        }
        fitted.folder = Self.collapsed(lead, folders, keepingLast: kept)
        return fitted
    }

    private static func split(_ folder: String) -> (lead: String, folders: [String]) {
        let lead = folder.hasPrefix("~/") ? "~/" : folder.hasPrefix("/") ? "/" : ""
        let folders = folder.dropFirst(lead.count).split(separator: "/").map(String.init)
        return (lead, folders)
    }

    private static func collapsed(_ lead: String, _ folders: [String], keepingLast count: Int) -> String {
        guard count < folders.count - 1 else { return lead + folders.map { $0 + "/" }.joined() }
        return lead + folders[0] + "/…/" + folders.suffix(count).map { $0 + "/" }.joined()
    }
}

// The short forms a list row shows, cut in the middle so the host and the folder nearest the page always read.
extension HeaderAddress {
    // The room a folder keeps beside a long filename, as in "~/…/scratch", and the least a cut filename still reads in.
    private static let folderRoom = 12
    private static let nameRoom = 20
    private static let segmentRoom = 8

    func shortFolder(within limit: Int) -> String {
        let parent = badge == .temporary ? (full as NSString).deletingLastPathComponent : folder
        return Self.shortPath(parent, within: limit)
    }

    func shortFile(within limit: Int) -> String {
        guard shown.count > limit || badge == .temporary else { return shown }
        let beside = limit - Self.folderRoom - 1
        guard name.count <= beside || beside >= Self.nameRoom else { return Self.cut(name, within: limit) }
        let name = Self.cut(name, within: beside)
        let folder = shortFolder(within: limit - name.count - 1)
        return folder.isEmpty || folder == "/" ? folder + name : "\(folder)/\(name)"
    }

    // A "#/" fragment is a single-page app's route, so it counts as path.
    func shortSite(within limit: Int) -> String {
        guard shown.count > limit else { return shown }
        let path = detail.prefix { $0 != "?" && ($0 != "#" || detail.contains("#/")) }
        guard name.count + path.count > limit else { return name + path }
        let segments = path.split(separator: "/").map(String.init)
        let lead = name + (segments.count > 1 ? "/…/" : "/")
        if let whole = Self.nearest(segments, after: lead, within: limit) { return whole }
        guard let last = segments.last, limit - lead.count >= Self.segmentRoom else {
            return Self.cut(name, within: limit)
        }
        return lead + Self.cut(last, within: limit - lead.count)
    }

    private static func shortPath(_ path: String, within limit: Int) -> String {
        let whole = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        guard whole.count > limit else { return whole }
        let (lead, folders) = split(whole)
        guard folders.count > 1 else { return cut(whole, within: limit) }
        return nearest(folders, after: "\(lead)\(folders[0])/…/", within: limit)
            ?? nearest(folders, after: "\(lead)…/", within: limit)
            ?? cut("\(lead)…/\(folders[folders.count - 1])", within: limit)
    }

    // As many of the last folders as fit after `lead`, or nil when the last alone does not.
    private static func nearest(_ folders: [String], after lead: String, within limit: Int) -> String? {
        var kept = ""
        for folder in folders.reversed() {
            let longer = kept.isEmpty ? folder : "\(folder)/\(kept)"
            guard lead.count + longer.count <= limit else { break }
            kept = longer
        }
        return kept.isEmpty ? nil : lead + kept
    }

    private static func cut(_ text: String, within limit: Int) -> String {
        guard text.count > limit else { return text }
        let kept = max(limit - 1, 0)
        return text.prefix(kept / 2) + "…" + text.suffix(kept - kept / 2)
    }
}
