import AppKit
internal import GhosttyKit

// A link the user opened in a terminal. A link the program chose (OSC 8) is checked first; one found in the text opens.
struct ClickedLink {
    let text: String
    let target: TerminalLinkTarget
    let isProgramLink: Bool
    let machine: String?

    init(_ text: String, kind: ghostty_action_open_url_kind_e, machine: String?, folder: URL?) {
        self.init(text, isProgramLink: Self.isProgramLink(kind), machine: machine, folder: folder)
    }

    init(_ text: String, isProgramLink: Bool, machine: String?, folder: URL?) {
        self.text = text
        self.machine = machine
        self.isProgramLink = isProgramLink
        target = TerminalLinkTarget(text, machine: machine, folder: folder)
    }

    // libghostty sends a link it found in the text as UNKNOWN, and its own files as TEXT or HTML.
    static func isProgramLink(_ kind: ghostty_action_open_url_kind_e) -> Bool {
        kind == GHOSTTY_ACTION_OPEN_URL_KIND_OSC8
    }

    var verdict: ProgramLinkPolicy.Verdict {
        guard isProgramLink else {
            switch target {
            case .url(let url), .file(let url): return .open(url)
            case .remoteFile(let link): return .openRemote(link)
            }
        }
        return ProgramLinkPolicy.verdict(for: text, target: target)
    }

    // A web link in a pane on another machine, once the policy lets it open. The chrome opens it as that machine's page.
    var remoteWebLink: RemoteWebLink? {
        guard let machine, case .open(let url) = verdict, WebLink.isWeb(url) else { return nil }
        return RemoteWebLink(url: url, machine: machine)
    }

    func open(from surface: TerminalSurface) {
        if let remoteWebLink { return Self.hand(remoteWebLink, from: surface) }
        Self.follow(verdict, from: surface)
    }

    // libghostty reports the click holding its renderer lock, and a new tab's focus change would wait on that lock.
    private static func hand(_ link: RemoteWebLink, from surface: TerminalSurface) {
        DispatchQueue.main.async { [weak surface] in
            guard let surface else { return }
            surface.delegate?.surface(surface, wantsToOpenRemotePage: link)
        }
    }

    private static func open(_ url: URL, from surface: TerminalSurface) {
        guard url.isFileURL, LinkedFile.paths(namedBy: url.path).count > 1 else {
            NSWorkspace.shared.open(url)
            return
        }
        weak let clicked = surface
        DispatchQueue.global(qos: .userInitiated).async {
            guard let verdict = ProgramLinkPolicy.inspectNumbered(url) else { return }
            DispatchQueue.main.async {
                if case .open(let file) = verdict {
                    NSWorkspace.shared.open(file)
                } else if let clicked {
                    follow(verdict, from: clicked)
                }
            }
        }
    }

    private static func follow(_ verdict: ProgramLinkPolicy.Verdict, from surface: TerminalSurface) {
        switch verdict {
        case .open(let url): open(url, from: surface)
        case .openRemote(let link): surface.delegate?.surface(surface, wantsToOpenRemoteFile: link)
        case .held(let link): surface.delegate?.surface(surface, heldLink: link)
        case .inspect(let url):
            weak let clicked = surface
            DispatchQueue.global(qos: .userInitiated).async {
                let verdict = ProgramLinkPolicy.inspect(url)
                DispatchQueue.main.async {
                    guard let clicked else { return }
                    follow(verdict, from: clicked)
                }
            }
        }
    }
}
