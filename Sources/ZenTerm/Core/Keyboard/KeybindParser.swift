import Foundation

enum KeybindParser {
    enum Line: Equatable {
        case bind(Chord, KeyInterceptor.ReservedChord)
        case unbind(KeyInterceptor.ReservedChord)
    }

    /// `unbind` is ghostty's word; its trigger-first line shape stays unsupported.
    private static let unbindWords: Set<String> = ["none", "unbind"]

    /// An empty chord is unparseable rather than `none`, since a trailing `=` is usually a slip.
    static func parse(_ value: String) -> Line? {
        guard let equals = value.firstIndex(of: "=") else { return nil }
        let lhs = value[..<equals].trimmingCharacters(in: .whitespaces)
        let rhs = value[value.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        guard let action = KeyInterceptor.ReservedChord(token: lhs) else { return nil }
        if unbindWords.contains(rhs.lowercased()) { return .unbind(action) }
        guard let chord = Chord.parse(rhs) else { return nil }
        return .bind(chord, action)
    }
}
