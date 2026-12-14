/// A key `zen pane keys` presses, in the CLI spelling (`enter`, `a`, `ctrl-c`, `alt-x`).
public struct PaneKey: Equatable, Sendable {
    private enum Parse {
        case key([String], String)
        case blocked(String)
        case unknownModifier(String)
        case notAKey
    }

    // The single-character bases `keys.rs` encodes, besides a letter or a digit.
    private static let marks: Set<Character> = ["`", "\\", "[", "]", ",", "=", "-", ".", "'", ";", "/"]

    // Named bases `keys.rs` encodes, aliases included (`esc`, `del`, `pgup`).
    private static let words: Set<String> = [
        "backspace", "backslash", "del", "delete", "down", "end", "enter", "esc", "escape", "home", "insert", "left",
        "pagedown", "pageup", "pgdn", "pgup", "return", "right", "space", "tab", "up",
    ]

    private static let modifiers = ["shift", "ctrl", "control", "alt", "meta", "opt"]
    private static let blocked = ["cmd", "super"]

    /// The usage line for a name that is not a key.
    public static let grammar: String = {
        let named = words.sorted().joined(separator: ", ")
        return "A key is a letter a-z, a digit, f1-f12, \(named), or the marks ` \\ [ ] , = - . ' ; /. "
            + "ctrl, control, alt, meta, opt and shift join with hyphens, as in ctrl-c, alt-x, shift-a. "
            + "Names are lowercase. cmd and super do not reach a pane."
    }()

    /// The CLI spelling, such as `ctrl-c` or `shift-a`.
    public let name: String

    private let modifiers: [String]
    private let base: String

    /// Nil for a name that is not a key. Matches case-sensitively, so `Enter` and `ctrl-C` are nil.
    public init?(name: String) {
        guard case .key(let modifiers, let base) = Self.diagnose(name) else { return nil }
        self.name = name
        self.modifiers = modifiers
        self.base = base
    }

    /// The key as zen-server names it: a hyphen before the key becomes a plus, and a minus key stays `-`.
    public var serverName: String { (modifiers + [base]).joined(separator: "+") }

    /// The usage error for a name `init` refuses, or nil when the name is a key.
    public static func rejection(of name: String) -> String? {
        switch diagnose(name) {
        case .key: return nil
        case .blocked(let word): return "\(word) does not reach a pane. \(grammar)"
        case .unknownModifier(let word): return "\(word) is not a modifier. \(grammar)"
        case .notAKey: return "\(name) is not a key. \(grammar)"
        }
    }

    private static func diagnose(_ name: String) -> Parse {
        if blocked.contains(name) { return .blocked(name) }
        var rest = Substring(name)
        var modifiers: [String] = []
        while !isBase(String(rest)) {
            guard let dash = rest.firstIndex(of: "-") else { return .notAKey }
            let word = String(rest[..<dash])
            if word.isEmpty { return .notAKey }
            if blocked.contains(word) { return .blocked(word) }
            guard Self.modifiers.contains(word) else { return .unknownModifier(word) }
            modifiers.append(word)
            rest = rest[rest.index(after: dash)...]
        }
        return .key(modifiers, String(rest))
    }

    private static func isBase(_ name: String) -> Bool {
        if name.count == 1, let character = name.first {
            return ("a"..."z").contains(character) || ("0"..."9").contains(character) || marks.contains(character)
        }
        return words.contains(name) || isFunctionKey(name)
    }

    // `f01` is f1: zen-server parses the digits after `f` and keeps 1 through 12.
    private static func isFunctionKey(_ name: String) -> Bool {
        guard name.first == "f" else { return false }
        let digits = name.dropFirst()
        guard !digits.isEmpty, digits.allSatisfy({ ("0"..."9").contains($0) }), let number = Int(digits) else {
            return false
        }
        return (1...12).contains(number)
    }
}
