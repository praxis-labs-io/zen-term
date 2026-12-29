import Foundation

/// A link the person asked for a menu on.
public struct TerminalLink: Sendable {
    /// The link as the terminal holds it.
    public let text: String
    /// The added machine whose terminal showed it. Nil: this Mac. A loopback `webPage` names a port there.
    public let machine: String?
    let clicked: ClickedLink

    // The hover that finds a link gives only its text, so where it came from is read off the screen. A target the pointer
    // is on is one the person can read. Any other is the program's own (OSC 8), as is one with a scheme, to be safe.
    init(_ text: String, isShown: Bool, machine: String?, folder: URL?) {
        self.text = text
        self.machine = machine
        let isPath = URL(string: text)?.scheme == nil
        clicked = ClickedLink(
            text, isProgramLink: !(isShown && isPath), machine: machine, folder: folder)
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

    /// The path of the file it names on `machine`, without a line and column. Nil for any other link, and for a refused
    /// one. On another machine it can start with `~` or be relative to the home folder, as in `RemoteFileLink`.
    public var filePath: String? { numberedPath.map(LinkedFile.unnumbered) }

    /// The line of `filePath` it names, nil for none.
    public var fileLine: Int? { numberedPath.flatMap(LinkedFile.line) }

    private var numberedPath: String? {
        switch clicked.verdict {
        case .open(let url), .inspect(let url): url.isFileURL ? url.path : nil
        case .openRemote(let file), .held(.remoteFileNeedsConfirmation(let file)): file.path
        case .held: nil
        }
    }

    /// Whether the program may have shown other text in place of the link.
    public var isProgramLink: Bool { clicked.isProgramLink }

    /// The file on this Mac that `filePath` leads to, past symlinks, checked as a program's link is. Reads the disk, so
    /// call it off the main thread.
    public func fileOnThisMac() throws(HeldLink.Refusal) -> URL {
        guard machine == nil, let filePath else { throw .malformed }
        switch ProgramLinkPolicy.inspect(URL(fileURLWithPath: filePath)) {
        case .held(.needsConfirmation(let file)):
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else {
                throw .malformed
            }
            return file
        case .held(.refused(_, let reason)): throw reason
        case .open, .openRemote, .inspect, .held: throw .malformed
        }
    }

    /// Opens it as a ⌘-click does. `surface` is the one that showed it, and its delegate hears of a link that waits.
    public func open(from surface: TerminalSurface) { clicked.open(from: surface) }
}
