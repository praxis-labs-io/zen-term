import Foundation
import UniformTypeIdentifiers

// What a program's link (OSC 8) may open on its own. The program chooses the text it prints over the link, so the
// person clicking cannot see the target: only schemes that run nothing open without asking.
enum ProgramLinkPolicy {
    enum Verdict: Equatable {
        case open(URL)
        case openRemote(RemoteFileLink)
        case held(HeldLink)
        // A local file decides by what is on disk, which is I/O the main thread never does.
        case inspect(URL)
    }

    static func verdict(for link: String, target: TerminalLinkTarget) -> Verdict {
        if TerminalLinkText.hasHiddenCharacters(link) {
            return .held(.refused(target: TerminalLinkText.revealed(link), reason: .hiddenCharacters))
        }
        switch target {
        case .remoteFile(let remote):
            guard !runsCode(extension: (remote.path as NSString).pathExtension) else {
                return .held(.refused(target: TerminalLinkText.revealed(remote.path), reason: .runsCode))
            }
            return .openRemote(remote)
        case .file(let url):
            return .inspect(url)
        case .url(let url):
            return verdict(for: url, link: link)
        }
    }

    private static func verdict(for url: URL, link: String) -> Verdict {
        let malformed = Verdict.held(.refused(target: TerminalLinkText.revealed(link), reason: .malformed))
        switch url.scheme?.lowercased() {
        case "http", "https":
            guard let host = url.host, !host.isEmpty else { return malformed }
            return .open(url)
        case "mailto":
            let address = URLComponents(url: url, resolvingAgainstBaseURL: false)?.path ?? ""
            return address.isEmpty ? malformed : .open(url)
        case "file":
            guard url.query == nil, url.fragment == nil, isThisMac(url.host) else { return malformed }
            return .inspect(url)
        default:
            return .held(.needsConfirmation(url))
        }
    }

    private static func isThisMac(_ host: String?) -> Bool {
        guard let host, !host.isEmpty else { return true }
        return host.caseInsensitiveCompare("localhost") == .orderedSame
    }

    // Judges what the link resolves to, so `..` or a symlink with a harmless name cannot hide an app behind it.
    static func inspect(_ url: URL) -> Verdict {
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
        let shown = TerminalLinkText.revealed(resolved.path)
        let values: URLResourceValues
        do {
            values = try resolved.resourceValues(forKeys: [
                .contentTypeKey, .isDirectoryKey, .isExecutableKey, .isRegularFileKey,
            ])
        } catch {
            return .held(.refused(target: shown, reason: .missing))
        }
        let isDirectory = values.isDirectory == true
        guard isDirectory || values.isRegularFile == true else {
            return .held(.refused(target: shown, reason: .malformed))
        }
        let runsCode =
            runsCode(extension: resolved.pathExtension)
            || values.contentType?.conforms(to: .application) == true
            || (!isDirectory && values.isExecutable == true)
        return runsCode ? .held(.refused(target: shown, reason: .runsCode)) : .open(resolved)
    }

    // Launch Services picks a handler by extension, and these handlers run what they open, executable bit or not.
    private static func runsCode(extension ext: String) -> Bool {
        launchingExtensions.contains(ext.lowercased())
    }

    private static let launchingExtensions: Set<String> = [
        "action", "app", "applescript", "class", "command", "desktop", "inetloc", "jar", "mobileconfig", "mpkg",
        "pkg", "scpt", "terminal", "tool", "url", "webloc", "workflow",
    ]
}
