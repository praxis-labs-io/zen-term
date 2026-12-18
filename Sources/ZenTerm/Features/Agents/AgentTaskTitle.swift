import ControlProtocol
import Foundation

// Finds the task in the pane title of any agent that reports OSC 7501, whatever its name.
enum AgentTaskTitle {
    static func task(
        in title: String, names: [String], directory: URL?, command: [String], resting: String?
    ) -> String? {
        guard !isCommandLine(title, of: command) else { return nil }
        let folder = directory.flatMap { PathDisplay.folderName($0) }
        let names = Set((names + [folder].compactMap { $0 }).map { plain($0) } + [""])
        let isEmpty = { saysNothing($0, names, directory) }

        let parts = Parts(title)
        let words = parts.words
        var segments = parts.segments
        while let last = segments.last, isEmpty(last) { segments.removeLast() }
        if parts.isWorking {
            let resting = resting.flatMap {
                task(in: $0, names: Array(names), directory: directory, command: command, resting: nil)
            }
            if let resting, holds(resting, segments, words) { return resting }
            segments = Array(segments.dropFirst())
        }
        while let first = segments.first, isEmpty(first) { segments.removeFirst() }

        guard let start = segments.first?.startIndex, let end = segments.last?.endIndex else { return nil }
        let shown = withoutNamePrefix(PaneIdentity.withoutStatus(words[start..<end].joined(separator: " ")), names)
        return plain(shown).isEmpty || PaneIdentity.isPath(shown, in: directory) ? nil : shown
    }

    static func isWorking(_ title: String) -> Bool { Parts(title).isWorking }

    // A spinner between separators of its own heads what the agent is doing now, and its task follows that.
    private struct Parts {
        let words: [Substring]
        var segments: [ArraySlice<Substring>]
        var isWorking = false

        init(_ title: String) {
            words = title.split(whereSeparator: \.isWhitespace)
            segments = words.split { isSeparator($0) }
            if let first = segments.first, plain(first) == "action required" { segments.removeFirst() }
            guard let spinner = segments.first, plain(spinner).isEmpty else { return }
            isWorking = true
            let rest = words[spinner.endIndex...]
            segments = rest.first.map { divider in rest.split { $0 == divider } } ?? []
        }
    }

    // The task at rest still ends the title, or the title ends with a cut copy of it.
    private static func holds(
        _ task: String, _ segments: [ArraySlice<Substring>], _ words: [Substring]
    ) -> Bool {
        guard let end = segments.last?.endIndex else { return false }
        return segments.enumerated().contains { index, segment in
            let tail = words[segment.startIndex..<end].joined(separator: " ")
            return tail == task || index > 0 && tail.hasSuffix("…") && task.hasPrefix(tail.dropLast())
        }
    }

    // The shell titles a pane with the command line it runs, and an agent that sets no title leaves it there.
    private static func isCommandLine(_ title: String, of command: [String]) -> Bool {
        let arguments = command.flatMap { $0.split(whereSeparator: \.isWhitespace) }
        let name = ProcessArguments.commandName(from: command)
        let script = arguments.firstIndex { ProcessArguments.programName(from: String($0)) == name } ?? 0
        let unquoted = title.filter { !"\"'".contains($0) }
        let whole = unquoted.split(whereSeparator: \.isWhitespace)
        let chained = unquoted.replacingOccurrences(of: ";", with: " && ").split(whereSeparator: \.isWhitespace)
        guard let last = chained.split(separator: "&&").last, !arguments.isEmpty else { return false }
        return [arguments[...], arguments[script...]].contains { run in
            [whole[...], last].contains { typed in
                program(run) == program(typed) && run.dropFirst().elementsEqual(typed.dropFirst())
            }
        }
    }

    private static func program(_ words: ArraySlice<Substring>) -> String? {
        words.first.flatMap { ProcessArguments.programName(from: String($0)) }
    }

    private static func saysNothing(_ words: ArraySlice<Substring>, _ names: Set<String>, _ directory: URL?) -> Bool {
        let text = plain(words)
        return names.contains(text) || signName(text).map(names.contains) == true
            || PaneIdentity.isPath(words.joined(separator: " "), in: directory)
    }

    // An agent can sign its title with a letter that spells its name: Unicode calls `π` GREEK SMALL LETTER PI.
    private static func signName(_ text: String) -> String? {
        guard let sign = text.unicodeScalars.first, text.unicodeScalars.count == 1 else { return nil }
        return sign.properties.name?.split(separator: " ").last?.lowercased()
    }

    private static func withoutNamePrefix(_ title: String, _ names: Set<String>) -> String {
        guard let colon = title.range(of: ": "), names.contains(plain(title[..<colon.lowerBound])) else { return title }
        return String(title[colon.upperBound...])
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
