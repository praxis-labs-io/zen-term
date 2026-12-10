import Foundation

/// Comment and quote rules shared by every `key = value` config parser and the writer.
public enum ConfigText {
    /// Where a line's `#` comment starts: a `#` after a space or at the start, outside quotes.
    public static func commentStart(in line: String) -> String.Index? {
        var inQuotes = false
        var previousWasSpace = true
        for index in line.indices {
            let character = line[index]
            if character == "\"" { inQuotes.toggle() }
            if character == "#", !inQuotes, previousWasSpace { return index }
            previousWasSpace = character.isWhitespace
        }
        return nil
    }

    public static func stripComment(_ line: String) -> String {
        guard let start = commentStart(in: line) else { return line }
        return String(line[..<start])
    }

    /// A `key = value` line's key and value, trimmed, with its comment cut. Nil for a blank line or one with no `=`.
    public static func entry(_ rawLine: String) -> (key: String, value: String)? {
        let line = stripComment(rawLine).trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty, let equals = line.firstIndex(of: "=") else { return nil }
        let key = line[..<equals].trimmingCharacters(in: .whitespaces)
        return (key, String(line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)))
    }

    public static func trailingComment(of line: String) -> String? {
        guard let start = commentStart(in: line) else { return nil }
        return String(line[start...])
    }

    public static func unquote(_ value: String) -> String {
        guard value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") else { return value }
        return String(value.dropFirst().dropLast())
    }
}
