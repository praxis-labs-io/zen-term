import ZenTermCore

/// Stores facts, not phrasing: keybind problems are built while `LoadedConfig.current` still holds the old config.
struct ConfigWarning: Hashable {
    enum Scope: Hashable {
        case keybind(KeyAction)
        case setting(key: String)
        case toolFloat(label: String)
        case toolFloatField(id: String, label: String)
        case keybindLine
    }

    enum Problem: Hashable {
        case chordTaken(KeyChord, by: KeyAction)
        case menuBind(KeyChord, menuItem: String?)
        case floatMenuKey(KeyChord, menuItem: String?)
        case unusableBind(KeyChord)
        // Worded by the core, because both apps report it.
        case reported(ProblemWords)
    }

    var scope: Scope
    var problem: Problem

    var isChordConflict: Bool {
        if case .chordTaken = problem { return true }
        return false
    }

    private static func owner(_ menuItem: String?) -> String {
        menuItem.map { "the \($0)" } ?? "a"
    }

    private var keybindActionToken: String {
        if case .keybind(let action) = scope { return action.token() }
        return ""
    }

    var title: String {
        if case .reported(let words) = problem { return words.title }
        switch scope {
        case .keybind(let action): return CommandCatalog.title(for: action)
        case .setting(let name), .toolFloat(let name), .toolFloatField(_, let name): return name
        case .keybindLine: return "Shortcut"
        }
    }

    var headline: String {
        switch problem {
        case .chordTaken: return "\(title) Has No Shortcut"
        case .menuBind, .floatMenuKey: return title
        case .unusableBind: return "\(title) Has an Unusable Shortcut"
        case .reported(let words): return words.headline
        }
    }

    var message: String {
        switch problem {
        case .chordTaken(let chord, let winner):
            return "\(chord.displayGlyph) goes to \(winner.token())."
        case .menuBind(let chord, let menuItem):
            return "\(keybindActionToken)=\(chord.configToken) is \(Self.owner(menuItem)) menu shortcut. Ignoring it."
        case .floatMenuKey(let chord, let menuItem):
            return "key:\(chord.configToken) is \(Self.owner(menuItem)) menu shortcut. Ignoring it."
        case .unusableBind(let chord):
            return "\(keybindActionToken)=\(chord.configToken) can't be typed on your keyboard. Ignoring it."
        case .reported(let words): return words.message
        }
    }

    /// Terse because it has to fit `ToastView.messageMaxWidth`.
    var detail: String {
        switch problem {
        case .chordTaken(let chord, let winner):
            return "\(chord.displayGlyph) → \(winner.token())"
        case .menuBind(let chord, let menuItem), .floatMenuKey(let chord, let menuItem):
            return "\(chord.configToken) → \(menuItem ?? "the menu")"
        case .unusableBind(let chord):
            return "\(chord.configToken) can't be typed"
        case .reported(let words): return words.detail
        }
    }

    // Two lines because a long title plus its detail overruns the toast column.
    var summary: String { "\(label)\n\(detail)" }

    var label: String { "\(title):" }

    /// Compared as a set: `ConfigWriter` sorts the lines it emits, so any Settings write can reorder them.
    static func announcement(
        for diagnostics: [ConfigWarning], alreadyAnnounced: [ConfigWarning]
    ) -> ToastContent? {
        guard Set(diagnostics) != Set(alreadyAnnounced) else { return nil }
        return toast(for: diagnostics)
    }

    static func toast(for diagnostics: [ConfigWarning]) -> ToastContent? {
        guard !diagnostics.isEmpty else { return nil }
        if diagnostics.count == 1, let only = diagnostics.first {
            return ToastContent(variant: .warning, title: only.headline, message: only.message)
        }
        return ToastContent(
            variant: .warning, title: "\(diagnostics.count) Problems in Your Config",
            message: diagnostics.map(\.summary).joined(separator: "\n\n"), messageLabels: Set(diagnostics.map(\.label)))
    }
}

extension ConfigWarning {
    init(_ diagnostic: ConfigDiagnostic) {
        let words = diagnostic.words()
        let scope: Scope =
            switch diagnostic.problem {
            case .invalidValue, .ignoredListItem, .clamped: .setting(key: diagnostic.key)
            case .unparseableKeybind: .keybindLine
            case .floatDropped, .floatReserved: .toolFloat(label: words.title)
            case .floatField(let id, let title, _): .toolFloatField(id: id, label: title)
            }
        self.init(scope: scope, problem: .reported(words))
    }
}
