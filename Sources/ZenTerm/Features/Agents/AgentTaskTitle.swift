import Foundation

// Finds the task in the pane title of any agent that reports OSC 7501, whatever its name.
enum AgentTaskTitle {
    static func task(in title: String, names: [String], directory: URL?) -> String? {
        guard !PaneIdentity.isPath(title, in: directory) else { return nil }
        let folder = directory.flatMap { PathDisplay.folderName($0) }
        let empty = Set((names + [folder].compactMap { $0 }).map { plain($0) } + [""])
        let words = title.split(whereSeparator: \.isWhitespace)
        var segments = words.split { isSeparator($0) }

        while let last = segments.last, empty.contains(plain(last)) { segments.removeLast() }
        if let first = segments.first, plain(first) == "action required" { segments.removeFirst() }
        segments = withoutActivity(segments)
        while let first = segments.first, empty.contains(plain(first)) || plain(first).count == 1 {
            segments.removeFirst()
        }

        guard let start = segments.first?.startIndex, let end = segments.last?.endIndex else { return nil }
        let shown = withoutNamePrefix(PaneIdentity.withoutStatus(words[start..<end].joined(separator: " ")), empty)
        return plain(shown).isEmpty ? nil : shown
    }

    // A spinner between separators of its own heads what the agent is doing now, and its task follows that.
    private static func withoutActivity(_ segments: [ArraySlice<Substring>]) -> [ArraySlice<Substring>] {
        let rest = segments.drop { plain($0).isEmpty }
        return Array(rest.count == segments.count ? rest : rest.dropFirst())
    }

    private static func withoutNamePrefix(_ title: String, _ names: Set<String>) -> String {
        let parts = title.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, parts[0].hasSuffix(":"), names.contains(plain(parts[0])) else { return title }
        return String(parts[1])
    }

    private static func isSeparator(_ word: Substring) -> Bool {
        guard let mark = word.unicodeScalars.first, word.unicodeScalars.count == 1 else { return false }
        return mark.properties.generalCategory == .dashPunctuation || "|·•:".unicodeScalars.contains(mark)
    }

    private static func plain(_ words: ArraySlice<Substring>) -> String { plain(words.joined(separator: " ")) }

    // `Claude Code` and `claude-code` are one name, and a spinner is none.
    private static func plain(_ text: some StringProtocol) -> String {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }
}
