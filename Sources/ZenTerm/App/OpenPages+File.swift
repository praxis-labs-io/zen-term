import Foundation
import PageKit
import TerminalKit

// A file link opened as a page, from the machine whose terminal showed it.
extension OpenPages {
    enum LinkedPage: Equatable {
        case opens(URL)
        case asksFirst(URL)
        case refused(ToastContent)

        func atLine(_ line: Int?) -> LinkedPage {
            guard let line else { return self }
            return switch self {
            case .opens(let file): .opens(PageCode.place(of: file, atLine: line))
            case .asksFirst, .refused: self
            }
        }
    }

    static func openFile(_ link: TerminalLink, clickedIn surface: TerminalSurface, of window: WindowController) {
        guard let path = link.filePath else { return }
        let remoteFiles = window.remoteFileOpener
        Task { [weak window, weak surface] in
            let page =
                if let machine = link.machine {
                    await page(
                        for: RemoteFileLink(path: path, machine: machine), isProgramLink: link.isProgramLink,
                        through: remoteFiles)
                } else {
                    await pageOnThisMac(for: link, at: path)
                }
            guard let window, let surface, workspace(showing: surface, in: window) != nil else { return }
            switch page.atLine(link.fileLine) {
            case .opens(let file): open(file, on: link.machine, clickedIn: surface, of: window)
            case .refused(let toast): window.showToast(toast)
            case .asksFirst(let file):
                HeldLinkPrompt.confirmPage(at: file.path, on: link.machine, in: window) {
                    [weak window, weak surface] in
                    guard let window, let surface else { return }
                    open(file, on: link.machine, clickedIn: surface, of: window)
                }
            }
        }
    }

    static func page(
        for file: RemoteFileLink, isProgramLink: Bool, through remoteFiles: RemoteFileOpener?
    ) async -> LinkedPage {
        switch await remoteFiles?.resolve(file) ?? .failure(.unreachable) {
        case .success(let path): page(at: path, isProgramLink: isProgramLink)
        case .failure(let why): .refused(RemoteFileOpener.toast(why, link: file))
        }
    }

    private static func pageOnThisMac(for link: TerminalLink, at path: String) async -> LinkedPage {
        switch await fileOnThisMac(link) {
        case .success(let file): page(at: file.path, isProgramLink: link.isProgramLink)
        case .failure(let reason): refused(path, because: reason)
        }
    }

    // `path` is past its symlinks, so its name is the one the server types.
    private static func page(at path: String, isProgramLink: Bool) -> LinkedPage {
        if TerminalLinkText.hasHiddenCharacters(path) { return refused(path, because: .hiddenCharacters) }
        guard PageFileKind.isShown(path) else { return refused(path, because: .malformed) }
        let file = URL(fileURLWithPath: path, isDirectory: false)
        return isProgramLink && PageFileKind.runsScripts(path) ? .asksFirst(file) : .opens(file)
    }

    private static func refused(_ path: String, because reason: HeldLink.Refusal) -> LinkedPage {
        .refused(HeldLinkPrompt.refusal(of: TerminalLinkText.revealed(path), because: reason))
    }

    @concurrent
    nonisolated private static func fileOnThisMac(_ link: TerminalLink) async -> Result<URL, HeldLink.Refusal> {
        Result { () throws(HeldLink.Refusal) in try link.fileOnThisMac() }
    }
}
