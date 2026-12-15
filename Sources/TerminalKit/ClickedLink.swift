import AppKit
internal import GhosttyKit

// A link the user opened in a terminal. A link the program chose (OSC 8) is checked first; one found in the text opens.
struct ClickedLink {
    let text: String
    let target: TerminalLinkTarget
    let isProgramLink: Bool

    init(_ text: String, kind: ghostty_action_open_url_kind_e, machine: String?, folder: URL?) {
        self.text = text
        target = TerminalLinkTarget(text, machine: machine, folder: folder)
        isProgramLink = Self.isProgramLink(kind)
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

    func open(from surface: TerminalSurface) {
        Self.follow(verdict, from: surface)
    }

    private static func follow(_ verdict: ProgramLinkPolicy.Verdict, from surface: TerminalSurface) {
        switch verdict {
        case .open(let url): NSWorkspace.shared.open(url)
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
