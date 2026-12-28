import Foundation
import TerminalKit

// A file link opened as a page, from the machine whose terminal showed it.
extension OpenPages {
    static func openFile(_ link: TerminalLink, clickedIn surface: TerminalSurface, of window: WindowController) {
        guard let path = link.filePath else { return }
        if let machine = link.machine {
            openFile(at: path, on: machine, of: link, clickedIn: surface, in: window)
        } else {
            Task { [weak window, weak surface] in
                let found = await fileOnThisMac(link)
                guard let window, let surface else { return }
                switch found {
                case .success(let file) where !PageFileKind.isShown(file.path):
                    let target = TerminalLinkText.revealed(file.path)
                    window.showToast(HeldLinkPrompt.refusal(of: target, because: .malformed))
                case .success(let file): show(file, of: link, clickedIn: surface, in: window)
                case .failure(let reason):
                    window.showToast(HeldLinkPrompt.refusal(of: TerminalLinkText.revealed(path), because: reason))
                }
            }
        }
    }

    // Nil for a path under a home that is not known. Never looks at this Mac's disk, which holds another file there.
    static func file(at path: String, home: URL?) -> URL? {
        if path.hasPrefix("/") { return URL(fileURLWithPath: path, isDirectory: false) }
        let rest = path.hasPrefix("~/") ? String(path.dropFirst(2)) : path
        return home?.appending(path: rest, directoryHint: .notDirectory)
    }

    static func asksFirst(_ file: URL, isProgramLink: Bool) -> Bool {
        isProgramLink && PageFileKind.runsScripts(file.path)
    }

    private static func openFile(
        at path: String, on machine: String, of link: TerminalLink, clickedIn surface: TerminalSurface,
        in window: WindowController
    ) {
        if let file = file(at: path, home: nil) { return show(file, of: link, clickedIn: surface, in: window) }
        MachineWorkspaces.home(of: machineID(named: machine, in: window), among: window.listMachines?() ?? []) {
            [weak window, weak surface] home in
            guard let window, let surface else { return }
            guard home != MachineWorkspaces.unknownHome, let file = file(at: path, home: home) else {
                let link = RemoteFileLink(path: path, machine: machine)
                return window.showToast(RemoteFileOpener.toast(.unreachable, link: link))
            }
            show(file, of: link, clickedIn: surface, in: window)
        }
    }

    private static func show(
        _ file: URL, of link: TerminalLink, clickedIn surface: TerminalSurface, in window: WindowController
    ) {
        guard asksFirst(file, isProgramLink: link.isProgramLink) else {
            return open(file, on: link.machine, clickedIn: surface, of: window)
        }
        HeldLinkPrompt.confirmPage(at: file.path, on: link.machine, in: window) { [weak window, weak surface] in
            guard let window, let surface else { return }
            open(file, on: link.machine, clickedIn: surface, of: window)
        }
    }

    @concurrent
    nonisolated private static func fileOnThisMac(_ link: TerminalLink) async -> Result<URL, HeldLink.Refusal> {
        Result { () throws(HeldLink.Refusal) in try link.fileOnThisMac() }
    }
}
