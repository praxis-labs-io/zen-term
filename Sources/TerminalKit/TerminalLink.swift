import Foundation

/// A link the person asked for a menu on.
public struct TerminalLink {
    /// The link as the terminal holds it.
    public let text: String
    /// The added machine whose terminal showed it. Nil: this Mac. A loopback `webPage` names a port there.
    public let machine: String?
    private let clicked: ClickedLink

    // The hover that finds a link gives only its text, so where it came from is read off the screen. A target the pointer
    // is on is one the person can read. Any other is the program's own (OSC 8), as is one with a scheme, to be safe.
    init(_ text: String, isShown: Bool, machine: String?, folder: URL?) {
        self.text = text
        self.machine = machine
        let isPath = URL(string: text)?.scheme == nil
        clicked = ClickedLink(
            machine == nil && isPath ? Self.localPath(text, in: folder) : text, isProgramLink: !(isShown && isPath),
            machine: machine, folder: folder)
    }

    /// The web page it opens. Nil for any other link, and for one the surface holds back.
    public var webPage: URL? {
        guard case .open(let url) = clicked.verdict, WebLink.isWeb(url) else { return nil }
        return url
    }

    /// The file on this Mac it names, which may be missing.
    public var file: URL? {
        switch clicked.verdict {
        case .open(let url), .inspect(let url): url.isFileURL ? url : nil
        case .openRemote, .held: nil
        }
    }

    /// Opens it as a ⌘-click does. `surface` is the one that showed it, and its delegate hears of a link that waits.
    public func open(from surface: TerminalSurface) { clicked.open(from: surface) }

    private static func localPath(_ path: String, in folder: URL?) -> String {
        guard let folder, !path.hasPrefix("/"), !path.hasPrefix("~") else { return path }
        return folder.appending(path: path).path
    }
}
