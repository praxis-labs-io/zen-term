import AppKit

extension PageSurface {
    /// What the page offers now, in menu order: Back and Forward only where they lead, and file actions only for a file.
    public var actions: [PageAction] { menuState.actions }

    public func perform(_ action: PageAction) {
        switch action {
        case .back: goBack()
        case .forward: goForward()
        case .reload: reload()
        case .copyAddress: (source ?? url).map { Self.copy($0.absoluteString) }
        case .openInBrowser: url.map(PageBrowser.open)
        case .showInFinder: source.map { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
        case .openInDefaultApp:
            guard let source, NSWorkspace.shared.open(source) else { return NSSound.beep() }
        case .copyPath: source.map { Self.copy($0.path) }
        }
    }

    var menuState: PageMenuState {
        PageMenuState(
            address: url, file: source, isOnAnotherMachine: tunnel != nil, canGoBack: canGoBack,
            canGoForward: canGoForward, canOpenBeside: delegate?.pageCanOpenBeside(self) ?? false)
    }

    // A link's URL as another page loads it: the machine's rather than its forward's, and the file a served URL names.
    func address(ofLink url: URL) -> URL {
        let remote = tunnel?.remote(url) ?? url
        return file(showing: remote)?.withPlace(of: remote) ?? remote
    }

    private static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
