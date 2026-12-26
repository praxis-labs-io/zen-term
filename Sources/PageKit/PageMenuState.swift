import Foundation

// `address` and `file` are the page's machine's, never this Mac's end of a forward or a served folder's URL.
struct PageMenuState {
    var address: URL?
    var file: URL?
    var isOnAnotherMachine = false
    var canGoBack = false
    var canGoForward = false
    var canOpenBeside = false

    var actions: [PageAction] {
        var actions: [PageAction] = []
        if canGoBack { actions.append(.back) }
        if canGoForward { actions.append(.forward) }
        actions.append(.reload)
        guard file != nil || address.map(Self.isWeb) == true else { return actions }
        actions.append(.copyAddress)
        if file != nil {
            if !isOnAnotherMachine { actions += [.showInFinder, .openInDefaultApp] }
            actions.append(.copyPath)
        } else if address.map(reachesBrowser) == true {
            actions.append(.openInBrowser)
        }
        return actions
    }

    var offersBrowserForLinks: Bool { (file ?? address).map(reachesBrowser) ?? true }

    // A web page never opens a file on disk, which only a page that is itself a file may link to.
    func outcome(of choice: PageLinkChoice, link: URL) -> PageLinkChoice.Outcome {
        if choice == .download { return Self.isDownloadable(link) ? .download : .refused }
        guard Self.isWeb(link) || (link.isFileURL && file != nil) else { return .refused }
        switch choice {
        case .open(let destination): return .open(link, destination)
        case .browser: return reachesBrowser(link) ? .browser(link) : .refused
        case .download: return .download
        }
    }

    private func reachesBrowser(_ url: URL) -> Bool {
        !isOnAnotherMachine || !(url.isFileURL || PageAddress.isLoopback(url))
    }

    private static func isWeb(_ url: URL) -> Bool { ["http", "https"].contains(url.scheme?.lowercased()) }

    private static func isDownloadable(_ url: URL) -> Bool {
        isWeb(url) || ["file", "blob", "data"].contains(url.scheme?.lowercased())
    }
}
