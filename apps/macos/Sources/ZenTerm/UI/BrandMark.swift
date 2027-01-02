import AppKit

enum BrandMark {
    private static var loaded: [String: NSImage?] = [:]

    /// Returns a copy: callers set `size`, which on a shared instance would resize every other caller's mark.
    static func image(_ name: String) -> NSImage? {
        if let cached = loaded[name] { return cached?.copy() as? NSImage }
        let image = load(name)
        loaded[name] = image
        return image?.copy() as? NSImage
    }

    // For a mark whose colors are part of it: a gradient, or several fills a tint would flatten.
    static func artwork(_ name: String) -> NSImage? {
        guard let image = image(name) else { return nil }
        image.isTemplate = false
        return image
    }

    // A line icon drawn large, where the weight it has at chip size is too heavy. In units of its 24-unit grid.
    static func outline(_ name: String, weight: CGFloat) -> NSImage? {
        guard let url = url(name), let source = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let redrawn = source.replacingOccurrences(of: #"stroke-width="2""#, with: #"stroke-width="\#(weight)""#)
        guard let image = NSImage(data: Data(redrawn.utf8)) else { return nil }
        image.isTemplate = true
        return image
    }

    private static func load(_ name: String) -> NSImage? {
        guard let url = url(name), let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = true
        return image
    }

    private static func url(_ name: String) -> URL? {
        let bundle = ZenTermResources.bundle
        return bundle.url(forResource: name, withExtension: "svg", subdirectory: "assets/icons")
            ?? bundle.url(forResource: name, withExtension: "svg", subdirectory: "Resources")
    }
}
