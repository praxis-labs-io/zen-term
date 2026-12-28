import Foundation

// What a clicked link opens. A file link in a pane on another machine names that machine's file, never this Mac's.
enum TerminalLinkTarget: Equatable {
    case url(URL)
    case file(URL)
    case remoteFile(RemoteFileLink)

    // A scheme-less string is a path: `NSWorkspace.open` silently no-ops on it as a URL (ghostty-org/ghostty#8763).
    init(_ link: String, machine: String?, folder: URL?) {
        let parsed = URL(string: link).flatMap { $0.scheme == nil ? nil : $0 }
        switch (parsed, machine) {
        case (let url?, nil): self = .url(url)
        case (nil, nil): self = .file(Self.localFile(link, in: folder))
        case (let url?, _?) where !url.isFileURL: self = .url(url)
        case (let url, let machine?):
            self = .remoteFile(RemoteFileLink(path: Self.joined(url?.path ?? link, in: folder), machine: machine))
        }
    }

    // libghostty joins a relative path to the pane's folder only when that file exists, which `file:line` never does.
    private static func localFile(_ path: String, in folder: URL?) -> URL {
        let whole = joined(NSString(string: path).expandingTildeInPath, in: folder)
        return URL(fileURLWithPath: NSString(string: whole).standardizingPath)
    }

    // Left as clicked: `..` after a link on that machine names a folder only that machine can resolve.
    private static func joined(_ path: String, in folder: URL?) -> String {
        guard let folder, !path.hasPrefix("/"), path != "~", !path.hasPrefix("~/") else { return path }
        return folder.path.hasSuffix("/") ? folder.path + path : folder.path + "/" + path
    }
}
