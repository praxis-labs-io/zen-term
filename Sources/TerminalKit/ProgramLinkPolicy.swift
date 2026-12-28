import Foundation
import UniformTypeIdentifiers

// What a program's link (OSC 8) may open on its own. The program chooses the text it prints over the link, so the
// person clicking cannot see the target: only web and mail links open without asking.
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
            return verdict(for: remote, link: link)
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
            return hasRecipient(url) ? .open(url) : malformed
        case "file":
            guard url.query == nil, url.fragment == nil, isThisMac(url.host) else { return malformed }
            return .inspect(url)
        default:
            return .held(.needsConfirmation(url))
        }
    }

    // The path is left for that machine, so only the types its possible names give are known here.
    private static func verdict(for remote: RemoteFileLink, link: String) -> Verdict {
        let shown = TerminalLinkText.revealed(remote.path)
        if let url = URL(string: link), url.scheme != nil {
            guard url.query == nil, url.fragment == nil, names(remote.machine, url.host) else {
                return .held(.refused(target: TerminalLinkText.revealed(link), reason: .malformed))
            }
        }
        if TerminalLinkText.hasHiddenCharacters(remote.path) {
            return .held(.refused(target: shown, reason: .hiddenCharacters))
        }
        let extensions = LinkedFile.paths(namedBy: remote.path).map { ($0 as NSString).pathExtension }
        guard !extensions.contains(where: { launches($0) || runsCode(UTType(filenameExtension: $0)) }) else {
            return .held(.refused(target: shown, reason: .runsCode))
        }
        return .held(.remoteFileNeedsConfirmation(remote))
    }

    // RFC 6068 lets the address sit in the path or in a `to` field.
    private static func hasRecipient(_ url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        let to = parts.queryItems?.first { $0.name.lowercased() == "to" }?.value ?? ""
        return !parts.path.isEmpty || !to.isEmpty
    }

    private static func isThisMac(_ host: String?) -> Bool {
        guard let host, !host.isEmpty else { return true }
        return host.caseInsensitiveCompare("localhost") == .orderedSame
    }

    private static func names(_ machine: String, _ host: String?) -> Bool {
        guard let host, !isThisMac(host) else { return true }
        let label = host.split(separator: ".", maxSplits: 1).first.map(String.init) ?? host
        return [host, label].contains { $0.caseInsensitiveCompare(machine) == .orderedSame }
    }

    // A link found in the text opens unchecked, but a line number asks to read the file, so one that runs code asks first.
    static func inspectNumbered(_ url: URL) -> Verdict? {
        guard let file = LinkedFile.existing(url) else { return nil }
        guard file.path != url.path, case .held(.refused(_, .runsCode)) = inspect(file) else { return .open(file) }
        return .held(.needsConfirmation(file))
    }

    // Judges what the link resolves to, so `..`, a symlink or a Finder alias with a harmless name cannot hide an app.
    static func inspect(_ url: URL) -> Verdict {
        guard let resolved = resolve(LinkedFile.existing(url) ?? url) else {
            let shown = TerminalLinkText.revealed(url.standardizedFileURL.resolvingSymlinksInPath().path)
            return .held(.refused(target: shown, reason: .missing))
        }
        let shown = TerminalLinkText.revealed(resolved.url.path)
        let values = resolved.values
        let isDirectory = values.isDirectory == true
        guard isDirectory || values.isRegularFile == true, values.isAliasFile != true else {
            return .held(.refused(target: shown, reason: .malformed))
        }
        if TerminalLinkText.hasHiddenCharacters(resolved.url.path) {
            return .held(.refused(target: shown, reason: .hiddenCharacters))
        }
        let ext = resolved.url.pathExtension
        let named = UTType(filenameExtension: ext)
        let type = (try? resolved.url.resourceValues(forKeys: [.contentTypeKey]))?.contentType ?? named
        let runsCode =
            launches(ext) || runsCode(type) || (isDirectory && type?.conforms(to: .bundle) == true)
            || (!isDirectory && values.isExecutable == true && (named == nil || named?.isDynamic == true))
        return .held(runsCode ? .refused(target: shown, reason: .runsCode) : .needsConfirmation(resolved.url))
    }

    private static let fileKeys: Set<URLResourceKey> = [
        .isDirectoryKey, .isExecutableKey, .isRegularFileKey, .isAliasFileKey,
    ]

    // One alias is followed, without mounting a volume; an alias to another alias stays an alias and is refused.
    private static func resolve(_ url: URL) -> (url: URL, values: URLResourceValues)? {
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
        guard let values = try? resolved.resourceValues(forKeys: fileKeys) else { return nil }
        guard values.isAliasFile == true else { return (resolved, values) }
        guard
            let target = try? URL(resolvingAliasFileAt: resolved, options: [.withoutUI, .withoutMounting])
                .standardizedFileURL.resolvingSymlinksInPath(),
            let targetValues = try? target.resourceValues(forKeys: fileKeys)
        else { return nil }
        return (target, targetValues)
    }

    // An app runs, and a script's handler may run it: Python Launcher runs a `.py`, Terminal a `.command`.
    private static func runsCode(_ type: UTType?) -> Bool {
        guard let type else { return false }
        return type.conforms(to: .application) || type.conforms(to: .script)
    }

    // Launch Services picks a handler by extension, and these handlers run or follow what they open.
    private static func launches(_ ext: String) -> Bool {
        launchingExtensions.contains(ext.lowercased())
    }

    private static let launchingExtensions: Set<String> = [
        "action", "afploc", "app", "applescript", "class", "command", "desktop", "fileloc", "ftploc", "inetloc", "jar",
        "mobileconfig", "mpkg", "pkg", "scpt", "terminal", "tool", "url", "webloc", "workflow",
    ]
}
