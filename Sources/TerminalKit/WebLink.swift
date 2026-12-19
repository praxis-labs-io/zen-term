import Foundation

enum WebLink {
    static func url(_ link: String) -> URL? {
        URL(string: link).flatMap { isWeb($0) ? $0 : nil }
    }

    static func isWeb(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased()) && url.host?.isEmpty == false
    }
}
