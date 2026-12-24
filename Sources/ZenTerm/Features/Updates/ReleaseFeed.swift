import Foundation
import Sparkle

// Reads a release out of an appcast item: its notes, their marks and its page on the website.
enum ReleaseFeed {
    static let highlightsKey = "zenTermHighlights"
    private static let highlightsPrefix = "v1:"
    private static let noteLimit = 6

    static func release(from item: SUAppcastItem) -> AppUpdate.Release {
        AppUpdate.Release(
            version: item.displayVersionString,
            notes: notes(
                description: item.itemDescription,
                highlights: item.propertiesDictionary[highlightsKey] as? String),
            notesURL: notesURL(version: item.displayVersionString), isCritical: item.isCriticalUpdate)
    }

    static func notes(description: String?, highlights: String?) -> [ReleaseNote] {
        let bullets = bullets(in: description ?? "")
        guard let marks = marks(in: highlights), marks.count == bullets.count else {
            return bullets.prefix(noteLimit).map(ReleaseNote.plain)
        }
        return zip(bullets, marks).prefix(noteLimit).map { highlight($0, mark: $1) }
    }

    // Sparkle falls back to the build number when an item has no version string, and the site has no anchor for one.
    static func notesURL(version: String) -> URL? {
        guard version.wholeMatch(of: #/[0-9]+\.[0-9]+\.[0-9]+/#) != nil else { return nil }
        return URL(string: "https://zenterm.io/releases#v\(version)")
    }

    private static func bullets(in description: String) -> [String] {
        description
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("- ") || $0.hasPrefix("* ") }
            .map { $0.dropFirst(2).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private static func marks(in highlights: String?) -> [ReleaseNote.Mark]? {
        guard let highlights, highlights.hasPrefix(highlightsPrefix) else { return nil }
        return highlights.dropFirst(highlightsPrefix.count)
            .split(separator: ",", omittingEmptySubsequences: false)
            .map { ReleaseNote.Mark(rawValue: $0.trimmingCharacters(in: .whitespaces)) ?? .terminal }
    }

    private static func highlight(_ bullet: String, mark: ReleaseNote.Mark) -> ReleaseNote {
        guard let separator = bullet.dropFirst().range(of: ": ") else { return .plain(bullet) }
        return .highlight(
            title: bullet[..<separator.lowerBound].trimmingCharacters(in: .whitespaces),
            sentence: bullet[separator.upperBound...].trimmingCharacters(in: .whitespaces), mark: mark)
    }
}
