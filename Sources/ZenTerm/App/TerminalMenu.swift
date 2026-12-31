import AppKit
import TerminalKit

// The menu a right-click on a terminal opens, and what each item does to the pane that was clicked.
@MainActor
final class TerminalMenu {
    enum Action: Equatable {
        case openLink, openLinkInNewTab, openLinkInNewPaneRight, openInZenTerm, copyLink, showInFinder
        case copy, paste, findSelection, clearScreen

        var title: String {
            switch self {
            case .openLink: "Open Link"
            case .openLinkInNewTab: "Open Link in New Tab"
            case .openLinkInNewPaneRight: "Open Link in New Pane Right"
            case .openInZenTerm: "Open in ZenTerm"
            case .copyLink: "Copy Link"
            case .showInFinder: "Show in Finder"
            case .copy: "Copy"
            case .paste: "Paste"
            case .findSelection: CommandCatalog.title(for: .command(.searchSelection))
            case .clearScreen: CommandCatalog.title(for: .command(.clearScreen))
            }
        }

        var shortcut: RowMenu.Item.Shortcut? {
            switch self {
            case .copy: .mainMenu(#selector(NSText.copy(_:)))
            case .paste: .mainMenu(#selector(NSText.paste(_:)))
            case .findSelection: .command(.command(.searchSelection))
            case .clearScreen: .command(.command(.clearScreen))
            default: nil
            }
        }
    }

    struct Content {
        var opensPage = false
        var hasLink = false
        var namesFile = false
        var namesPageFile = false
        var hasSelection = false
        var canPaste = false
        var showsAlternateScreen = false
    }

    private unowned let window: WindowController
    private let menu = RowMenu()

    init(window: WindowController) { self.window = window }

    func open(
        on surface: TerminalSurface, in host: TerminalModeHost, at point: CGPoint, link: TerminalLink?
    ) {
        guard window.modal == nil, !window.isConfirmOpen else { return }
        LinkPreviewPresenter.shared.dismiss()
        let content = Content(
            opensPage: link?.webPage != nil, hasLink: link != nil, namesFile: link?.file != nil,
            namesPageFile: link?.filePath.map(PageFileKind.isShown) == true, hasSelection: surface.selectedText != nil,
            canPaste: TerminalPaste.isOffered(by: .general),
            showsAlternateScreen: surface.grid?.showsAlternateScreen == true)
        let groups = Self.groups(content, header: host.header) { [weak self, weak surface] action in
            guard let self, let surface else { return }
            perform(action, on: surface, link: link)
        }
        menu.open(groups, from: surface.view, placement: .atPointer(point))
    }

    static func groups(_ content: Content, header: PaneHeader?, act: @escaping (Action) -> Void) -> [[RowMenu.Item]] {
        func items(_ actions: [(Action, Bool)]) -> [RowMenu.Item] {
            actions.filter(\.1).map { action, _ in
                RowMenu.Item(title: action.title, shortcut: action.shortcut) { act(action) }
            }
        }
        let opensBeside = content.opensPage && header?.offers(.splitVertical) == true
        return [
            items([
                (.openLink, content.hasLink), (.openLinkInNewTab, content.opensPage),
                (.openLinkInNewPaneRight, opensBeside), (.openInZenTerm, content.namesPageFile),
                (.copyLink, content.hasLink), (.showInFinder, content.namesFile),
            ]),
            items([
                (.copy, content.hasSelection), (.paste, content.canPaste), (.findSelection, content.hasSelection),
            ]),
            header.map { PaneMenu.items(PaneMenu.arranging, of: $0) } ?? [],
            items([(.clearScreen, !content.showsAlternateScreen)]),
            header.map { PaneMenu.items(PaneMenu.closing, of: $0) } ?? [],
        ]
    }

    // The press focused the pane. An agent can move focus while the menu is open, so it is asked for again.
    private func perform(_ action: Action, on surface: TerminalSurface, link: TerminalLink?) {
        if window.modeTarget?.surface !== surface { surface.delegate?.surfaceWantsFocus(surface) }
        guard window.modeTarget?.surface === surface else { return }
        switch action {
        case .openLink: link?.open(from: surface)
        case .openLinkInNewTab:
            link?.webPage.map { OpenPages.open($0, on: link?.machine, clickedIn: surface, of: window) }
        case .openLinkInNewPaneRight:
            guard let page = link?.webPage, !window.offline.refuses(window.activeWorkspace, .split) else { return }
            window.openPage(page.absoluteString, at: .right)
        case .openInZenTerm: link.map { OpenPages.openFile($0, clickedIn: surface, of: window) }
        case .copyLink: link.map { PaneMenu.copy($0.text) }
        case .showInFinder: link?.file.map(showInFinder)
        case .copy: window.copy(nil)
        case .paste: window.paste(nil)
        case .findSelection: window.handle(.command(.searchSelection))
        case .clearScreen: window.handle(.command(.clearScreen))
        }
    }

    private func showInFinder(_ link: URL) {
        DispatchQueue.global(qos: .userInitiated).async { [weak window] in
            let found = LinkedFile.existing(link)
            DispatchQueue.main.async {
                guard let found else {
                    let path = TerminalLinkText.revealed(link.path)
                    window?.showToast(HeldLinkPrompt.refusal(of: path, because: .missing))
                    return
                }
                NSWorkspace.shared.activateFileViewerSelecting([found])
            }
        }
    }
}

extension TerminalSurface {
    var selectedText: String? { copySelection().flatMap { $0.isEmpty ? nil : $0 } }
}
