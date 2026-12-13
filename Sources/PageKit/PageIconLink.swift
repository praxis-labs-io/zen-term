import Foundation

// A `<link>` a page declares, read for the icons a chip can draw.
struct PageIconLink: Sendable, Equatable {
    let rel: String
    let url: URL
    var sizes = ""
    var type = ""

    // An icon on disk is never read for a site, so only a fetched or inline one counts.
    private static let fetched: Set<String> = ["http", "https", "data"]
    private static let touchIcons: Set<String> = ["apple-touch-icon", "apple-touch-icon-precomposed"]

    private enum Fit: Comparable {
        case scalable
        case atLeast(Int)
        case unsized
        case unsizedTouchIcon
        case under(shortBy: Int)
    }

    static func candidates(among links: [PageIconLink], at page: URL, pixels: Int) -> [URL] {
        let ranked = links.enumerated()
            .compactMap { index, link in link.fit(pixels).map { (fit: $0, index: index, url: link.url) } }
            .sorted { ($0.fit, $0.index) < ($1.fit, $1.index) }
            .map(\.url)
        var urls: [URL] = []
        for url in ranked + [URL(string: "/favicon.ico", relativeTo: page)?.absoluteURL].compactMap({ $0 })
        where !urls.contains(url) {
            urls.append(url)
        }
        return urls
    }

    private func fit(_ pixels: Int) -> Fit? {
        let rels = Set(rel.lowercased().split(whereSeparator: \.isWhitespace).map(String.init))
        let isTouchIcon = !rels.isDisjoint(with: Self.touchIcons)
        guard rels.contains("icon") || isTouchIcon, Self.fetched.contains(url.scheme?.lowercased() ?? "") else {
            return nil
        }
        let declared = sizes.lowercased().split(whereSeparator: \.isWhitespace)
        let isVector = type.lowercased().hasPrefix("image/svg") || url.pathExtension.lowercased() == "svg"
        if isVector || declared.contains("any") { return .scalable }
        let widths = declared.compactMap { size -> Int? in
            let dimensions = size.split(separator: "x", omittingEmptySubsequences: false)
            guard dimensions.count == 2, let width = Int(dimensions[0]), let height = Int(dimensions[1]),
                width > 0, height > 0
            else { return nil }
            return width
        }
        if let enough = widths.filter({ $0 >= pixels }).min() { return .atLeast(enough) }
        if let largest = widths.max() { return .under(shortBy: pixels - largest) }
        return isTouchIcon ? .unsizedTouchIcon : .unsized
    }
}
