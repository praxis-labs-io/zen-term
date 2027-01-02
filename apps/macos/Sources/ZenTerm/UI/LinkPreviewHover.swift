import AppKit

// Which pane's hovered link the preview shows. Pane-to-pane moves deliver the old exit and new hover in no guaranteed order.
struct LinkPreviewHover {
    enum Change: Equatable {
        case keep, hide
        case show(String)
    }

    private(set) weak var owner: NSView?
    private var url: String?

    // An unchanged URL keeps the card put: libghostty re-reports it on every pointer move.
    mutating func hover(_ url: String?, from source: NSView) -> Change {
        guard let url else {
            guard owner === source else { return .keep }
            end()
            return .hide
        }
        if owner === source, self.url == url { return .keep }
        owner = source
        self.url = url
        return .show(url)
    }

    mutating func end() {
        owner = nil
        url = nil
    }
}
