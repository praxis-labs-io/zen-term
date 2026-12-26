import Foundation
import ServerKit

// Offers a config from v2.1.0 or earlier the default shortcuts moved since.
nonisolated enum MovedShortcuts {
    private static let former: [(action: ReservedChord, chord: Chord)] = [
        (.prevTab, Chord(command: true, key: "[")),
        (.nextTab, Chord(command: true, key: "]")),
        (.prevPane, Chord(command: true, shift: true, key: "[")),
        (.nextPane, Chord(command: true, shift: true, key: "]")),
        (.moveTabLeft, Chord(command: true, option: true, key: "[")),
        (.moveTabRight, Chord(command: true, option: true, key: "]")),
        (.newWorkspace, Chord(command: true, control: true, key: "t")),
        (.newWindow, Chord(command: true, key: "n")),
        (.fillScreen, Chord(command: true, key: "⏎")),
        (.dismissToast, Chord(command: true, shift: true, key: "n")),
        (.dismissAllToasts, Chord(command: true, shift: true, option: true, key: "n")),
    ]

    @MainActor
    static func typeableChords(canType: @MainActor (Chord) -> Bool = KeyboardLayout.canType) -> Set<Chord> {
        Set(former.map(\.chord).filter { canType($0) })
    }

    // A default that loses its chord is unbound, or each launch would report the conflict.
    static func linesKeepingFormer(in configText: String, typeable: Set<Chord>) -> [KeybindParser.Line] {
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
        let kept = former.filter {
            !named.contains($0.action) && !claimed.contains($0.chord) && typeable.contains($0.chord)
        }
        named.formUnion(kept.map(\.action))
        let losers = kept.compactMap { KeymapDefaults.map[$0.chord] }.filter { !named.contains($0) }
        return kept.map { .bind($0.chord, $0.action) } + losers.map { .unbind($0) }
    }

    static func message(
        for configText: String, typeable: Set<Chord>, keymap: [Chord: ReservedChord]
    ) -> String {
        var moved: Set<ReservedChord> = []
        for case .bind(_, let action) in linesKeepingFormer(in: configText, typeable: typeable) { moved.insert(action) }

        func switches(_ actions: [ReservedChord], _ noun: String) -> String {
            let glyphs = actions.compactMap { Chord.displayed($0, in: keymap)?.displayGlyph }
            switch glyphs.count {
            case 0: return "No shortcut switches \(noun) now."
            case 1: return "\(glyphs[0]) now switches \(noun)."
            default: return "\(glyphs.joined(separator: " and ")) now switch \(noun)."
            }
        }

        var lines: [String] = []
        if !moved.isDisjoint(with: [.prevPane, .nextPane]) { lines.append(switches([.prevPane, .nextPane], "panes")) }
        if !moved.isDisjoint(with: [.prevTab, .nextTab]) { lines.append(switches([.prevTab, .nextTab], "tabs")) }
        let movedTabs = former.filter {
            moved.contains($0.action) && [.moveTabLeft, .moveTabRight].contains($0.action)
        }
        let machines = movedTabs.compactMap { keymap[$0.chord] }.filter { [.prevMachine, .nextMachine].contains($0) }
        if !machines.isEmpty {
            lines.append(switches(machines, "machines"))
            lines.append(machines.count == 1 ? "It used to move tabs." : "They used to move tabs.")
        } else if !movedTabs.isEmpty {
            lines.append("No shortcut moves tabs now.")
        }

        func now(_ action: ReservedChord, _ does: String) -> String {
            Chord.displayed(action, in: keymap).map { "\($0.displayGlyph) now \(does)." } ?? "No shortcut \(does) now."
        }
        if moved.contains(.newWorkspace) { lines.append(now(.newWorkspace, "opens a workspace")) }
        if moved.contains(.newWindow) { lines.append(now(.newWindow, "opens a window")) }
        if moved.contains(.fillScreen) {
            lines.append(
                keymap[Chord(command: true, key: "⏎")] == .splitBestFit
                    ? now(.splitBestFit, "splits a pane") : "No shortcut fills the screen now.")
        }
        if moved.contains(.dismissToast) {
            lines.append(now(.dismissToast, "dismisses a notice"))
        } else if moved.contains(.dismissAllToasts) {
            lines.append(now(.dismissAllToasts, "dismisses all notices"))
        }
        return lines.joined(separator: "\n")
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
        AppConfig.write(
            preparing: {
                let typeable = typeableChords()
                return { root in
                    try ConfigWriter.addKeybinds(configRoot: root) { linesKeepingFormer(in: $0, typeable: typeable) }
                }
            },
            completion: { result in
                if case .failure(let error) = result {
                    completion(failedToast(reason: error.localizedDescription))
                } else {
                    completion(nil)
                }
            })
    }

    @MainActor
    static func toast(message: String) -> ToastContent {
        ToastContent(variant: .info, title: "Default Shortcuts Changed", message: message)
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
        toast: MovedShortcuts.toast(
            message: MovedShortcuts.message(
                for: "", typeable: MovedShortcuts.typeableChords(canType: { _ in true }), keymap: KeymapDefaults.map)),
        toastForConfig: {
            MovedShortcuts.toast(
                message: MovedShortcuts.message(
                    for: $0, typeable: MovedShortcuts.typeableChords(), keymap: GeneralConfig.current.keymap))
        },
        asksUntilAnswered: true,
        isHeld: { !MovedShortcuts.linesKeepingFormer(in: $0, typeable: MovedShortcuts.typeableChords()).isEmpty })
}
