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
        case (nil, nil): self = .file(URL(fileURLWithPath: NSString(string: link).standardizingPath))
        case (let url?, _?) where !url.isFileURL: self = .url(url)
        case (let url, let machine?):
            self = .remoteFile(RemoteFileLink(path: Self.remotePath(url?.path ?? link, in: folder), machine: machine))
        }
    }

    private static func remotePath(_ path: String, in folder: URL?) -> String {
        if path.hasPrefix("/") { return URL(fileURLWithPath: path).standardized.path }
        guard let folder, path != "~", !path.hasPrefix("~/") else { return path }
        return folder.appendingPathComponent(path).standardized.path
    }
}
