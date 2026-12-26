import Foundation
import ServerKit

// Offers a config from v2.1.0 or earlier the tab, pane and Move Tab shortcuts moved since.
nonisolated enum MovedShortcuts {
    private static let former: [(action: ReservedChord, chord: Chord)] = [
        (.prevTab, Chord(command: true, key: "[")),
        (.nextTab, Chord(command: true, key: "]")),
        (.prevPane, Chord(command: true, shift: true, key: "[")),
        (.nextPane, Chord(command: true, shift: true, key: "]")),
        (.moveTabLeft, Chord(command: true, option: true, key: "[")),
        (.moveTabRight, Chord(command: true, option: true, key: "]")),
    ]

    // An action or chord the config already names is the user's choice, so neither is touched. A default that loses
    // its chord is unbound, or each launch would report the conflict.
    static func linesKeepingFormer(in configText: String) -> [KeybindParser.Line] {
        var named: Set<ReservedChord> = []
        var claimed: Set<Chord> = []
        for line in configText.split(whereSeparator: \.isNewline) {
            guard let entry = ConfigText.entry(String(line)) else { continue }
            switch entry.key {
            case "keybind":
                switch KeybindParser.parse(entry.value) {
                case .bind(let chord, let action):
                    named.insert(action)
                    claimed.insert(chord)
                case .unbind(let action): named.insert(action)
                case nil: break
                }
            case "float":
                if let chord = ToolFloatParser.fields(entry.value)["key"].flatMap(Chord.parse) { claimed.insert(chord) }
            default: break
            }
        }
        let kept = former.filter { !named.contains($0.action) && !claimed.contains($0.chord) }
        named.formUnion(kept.map(\.action))
        let losers = kept.compactMap { KeymapDefaults.map[$0.chord] }.filter { !named.contains($0) }
        return kept.map { .bind($0.chord, $0.action) } + losers.map { .unbind($0) }
    }

    @MainActor
    static func offer(_ content: ToastContent, in toasts: ToastPresenter, onAnswer: @escaping () -> Void) {
        let shown = toasts.showDismissible(content) { dismiss in
            actions(
                useNew: {
                    dismiss()
                    onAnswer()
                },
                keepOld: {
                    dismiss()
                    keepFormer { failure in
                        if let failure { toasts.show(failure) } else { onAnswer() }
                    }
                })
        }
        let dismiss = shown.onClose
        shown.onClose = {
            dismiss?()
            onAnswer()
        }
    }

    @MainActor
    static func actions(useNew: @escaping () -> Void, keepOld: @escaping () -> Void) -> [ToastAction] {
        [
            ToastAction(title: "Use New Shortcuts", kind: .cancel, run: useNew),
            ToastAction(title: "Keep Old Shortcuts", kind: .primary, run: keepOld),
        ]
    }

    @MainActor
    private static func keepFormer(completion: @escaping (ToastContent?) -> Void) {
        AppConfig.write {
            try ConfigWriter.addKeybinds(configRoot: $0, linesKeepingFormer)
        } completion: { result in
            if case .failure(let error) = result {
                completion(failedToast(reason: error.localizedDescription))
            } else {
                completion(nil)
            }
        }
    }

    @MainActor
    static func failedToast(reason: String) -> ToastContent {
        ToastContent(
            variant: .warning, title: "Couldn't Keep Old Shortcuts",
            message: "Failed to update the config file: \(reason)")
    }
}

extension RetiredSettingNotice.Setting {
    static let movedShortcuts = Self(
        shownKey: "MovedShortcutsNoticeAnswered",
        toast: ToastContent(
            variant: .info, title: "Default Shortcuts Changed",
            message: [
                (ReservedChord.prevPane, ReservedChord.nextPane, "panes"), (.prevTab, .nextTab, "tabs"),
                (.prevMachine, .nextMachine, "machines"),
            ].map { "\(glyph($0)) and \(glyph($1)) now switch \($2)." }.joined(separator: "\n")),
        asksUntilAnswered: true,
        isHeld: { !MovedShortcuts.linesKeepingFormer(in: $0).isEmpty })

    private static func glyph(_ action: ReservedChord) -> String {
        KeymapDefaults.chords(of: action).first?.displayGlyph ?? ""
    }
}
