import Foundation

enum PageLinkChoice: Equatable {
    case open(PageLinkDestination)
    case browser
    case download

    enum Outcome: Equatable {
        case open(URL, PageLinkDestination)
        case browser(URL)
        case download
        case refused
    }

    var symbol: String {
        switch self {
        case .open(.newTab): "plus.rectangle.on.rectangle"
        case .open(.newPaneRight): "rectangle.split.2x1"
        case .browser: "safari"
        case .download: "arrow.down.circle"
        }
    }
}
