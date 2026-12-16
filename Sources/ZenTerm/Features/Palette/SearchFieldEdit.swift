import Foundation

// A palette's query never starts with a space.
enum SearchFieldEdit: Equatable {
    case asProposed
    case ignored
    case replaced(NSRange, String)

    static func deciding(
        _ replacement: String, over range: NSRange, of text: String, ignoresSpaces: Bool
    ) -> SearchFieldEdit {
        let kept = String(replacement.drop(while: \.isWhitespace))
        if !replacement.isEmpty, kept.isEmpty, ignoresSpaces || range.location == 0 { return .ignored }
        guard range.location == 0 else { return .asProposed }
        if !replacement.isEmpty { return kept == replacement ? .asProposed : .replaced(range, kept) }
        let rest = (text as NSString).substring(from: NSMaxRange(range))
        let spaces = rest.prefix(while: \.isWhitespace).utf16.count
        return spaces == 0 ? .asProposed : .replaced(NSRange(location: 0, length: range.length + spaces), "")
    }
}
