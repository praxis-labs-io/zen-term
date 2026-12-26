enum PageMenuLayout {
    struct Item {
        let identifier: String?
        var title = ""
        var isSeparator = false
        var isEnabled = true
    }

    // `carrier` is the index of WebKit's new-window item, which reports the link's URL when it runs.
    enum Entry: Equatable {
        case kept(Int)
        case separator
        case link(PageLinkChoice, title: String, carrier: Int)
        case page(PageAction)
    }

    enum WebKitItem: String {
        case openLinkInNewWindow = "WKMenuItemIdentifierOpenLinkInNewWindow"
        case downloadLinkedFile = "WKMenuItemIdentifierDownloadLinkedFile"
        case copyLink = "WKMenuItemIdentifierCopyLink"
        case openImageInNewWindow = "WKMenuItemIdentifierOpenImageInNewWindow"
        case downloadImage = "WKMenuItemIdentifierDownloadImage"
        case openMediaInNewWindow = "WKMenuItemIdentifierOpenMediaInNewWindow"
        case downloadMedia = "WKMenuItemIdentifierDownloadMedia"
        case openFrameInNewWindow = "WKMenuItemIdentifierOpenFrameInNewWindow"
        case goBack = "WKMenuItemIdentifierGoBack"
        case goForward = "WKMenuItemIdentifierGoForward"
        case reload = "WKMenuItemIdentifierReload"

        var isNavigation: Bool { self == .goBack || self == .goForward || self == .reload }
    }

    // Nil when WebKit's items carry no identifier this knows, so the menu stays as it is.
    static func entries(for items: [Item], state: PageMenuState) -> [Entry]? {
        let known = items.map { $0.identifier.flatMap(WebKitItem.init) }
        guard known.contains(where: { $0 != nil }) else { return nil }
        func carrier(_ item: WebKitItem) -> Int? { items.indices.first { known[$0] == item && items[$0].isEnabled } }
        let linkCarrier = carrier(.openLinkInNewWindow)
        let linkDownload = linkCarrier.flatMap { carrier in
            known.firstIndex(of: .downloadLinkedFile).flatMap {
                items[$0].isEnabled ? Entry.link(.download, title: items[$0].title, carrier: carrier) : nil
            }
        }
        func download(at index: Int, carriedBy item: WebKitItem) -> [Entry] {
            guard items[index].isEnabled, let carrier = carrier(item) else { return [] }
            return [.link(.download, title: items[index].title, carrier: carrier)]
        }
        let navigationEnd = known.lastIndex { $0?.isNavigation == true }.map { last in
            items[last...].firstIndex(where: \.isSeparator) ?? items.endIndex
        }
        let pageActions = state.actions.filter { !$0.isNavigation }.map(Entry.page)

        var entries: [Entry] = []
        for index in items.indices {
            if index == navigationEnd, !pageActions.isEmpty { entries += [.separator] + pageActions }
            switch known[index] {
            case _? where !items[index].isEnabled: break
            case .openLinkInNewWindow?: entries += linkEntries(carrier: index, state: state)
            case .copyLink?: entries += [.kept(index)] + [linkDownload].compactMap { $0 }
            case .downloadLinkedFile?:
                if !known.contains(.copyLink) { entries += [linkDownload].compactMap { $0 } }
            case .openImageInNewWindow?, .openMediaInNewWindow?, .openFrameInNewWindow?:
                let title = items[index].title.replacing("New Window", with: "New Tab")
                entries.append(.link(.open(.newTab), title: title, carrier: index))
            case .downloadImage?: entries += download(at: index, carriedBy: .openImageInNewWindow)
            case .downloadMedia?: entries += download(at: index, carriedBy: .openMediaInNewWindow)
            case .goBack?: entries.append(.page(.back))
            case .goForward?: entries.append(.page(.forward))
            case .reload?: entries.append(.page(.reload))
            case nil: entries.append(items[index].isSeparator ? .separator : .kept(index))
            }
        }
        if navigationEnd == items.endIndex, !pageActions.isEmpty { entries += [.separator] + pageActions }
        return entries
    }

    private static func linkEntries(carrier: Int, state: PageMenuState) -> [Entry] {
        var entries = [Entry.link(.open(.newTab), title: "Open Link in New Tab", carrier: carrier)]
        if state.canOpenBeside {
            entries.append(.link(.open(.newPaneRight), title: "Open Link in New Pane Right", carrier: carrier))
        }
        if state.offersBrowserForLinks {
            entries.append(.link(.browser, title: "Open Link in Browser", carrier: carrier))
        }
        return entries
    }
}
