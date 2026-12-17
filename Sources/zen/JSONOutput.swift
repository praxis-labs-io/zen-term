import Foundation

enum JSONOutput {
    static func text(_ value: some Encodable) throws -> String {
        try encoded(value, [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    // JSONEncoder leaves these three line breaks unescaped in a string.
    static func line(_ value: some Encodable) throws -> String {
        ["\u{85}": "\\u0085", "\u{2028}": "\\u2028", "\u{2029}": "\\u2029"].reduce(
            try encoded(value, [.sortedKeys, .withoutEscapingSlashes])
        ) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
    }

    private static func encoded(_ value: some Encodable, _ formatting: JSONEncoder.OutputFormatting) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = formatting
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
}
