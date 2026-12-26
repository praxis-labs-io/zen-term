/// Something a person does to the page shown, from its right-click menu or its header.
public enum PageAction: Equatable, Sendable {
    case back
    case forward
    case reload
    case copyAddress
    case openInBrowser
    case showInFinder
    case openInDefaultApp
    case copyPath

    public var title: String {
        switch self {
        case .back: "Back"
        case .forward: "Forward"
        case .reload: "Reload"
        case .copyAddress: "Copy Page Address"
        case .openInBrowser: "Open in Browser"
        case .showInFinder: "Show in Finder"
        case .openInDefaultApp: "Open in Default App"
        case .copyPath: "Copy Path"
        }
    }

    var symbol: String {
        switch self {
        case .back: "chevron.backward"
        case .forward: "chevron.forward"
        case .reload: "arrow.clockwise"
        case .copyAddress: "link"
        case .openInBrowser: "safari"
        case .showInFinder: "folder"
        case .openInDefaultApp: "arrow.up.forward.app"
        case .copyPath: "document.on.document"
        }
    }

    var isNavigation: Bool { self == .back || self == .forward || self == .reload }
}
