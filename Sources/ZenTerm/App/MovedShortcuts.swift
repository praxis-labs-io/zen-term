import AppKit
import ServerKit
import ZenTermCore

// Offers a config from v2.1.0 or earlier the default shortcuts moved since.
nonisolated enum MovedShortcuts {
    private static let former: [(action: KeyAction, chord: KeyChord)] = [
        (.command(.prevTab), KeyChord(command: true, key: "[")),
        (.command(.nextTab), KeyChord(command: true, key: "]")),
        (.command(.prevPane), KeyChord(command: true, shift: true, key: "[")),
        (.command(.nextPane), KeyChord(command: true, shift: true, key: "]")),
        (.command(.moveTabLeft), KeyChord(command: true, option: true, key: "[")),
        (.command(.moveTabRight), KeyChord(command: true, option: true, key: "]")),
        (.command(.newWorkspace), KeyChord(command: true, control: true, key: "t")),
        (.command(.newWindow), KeyChord(command: true, key: "n")),
        (.command(.fillScreen), KeyChord(command: true, key: "enter")),
        (.command(.dismissToast), KeyChord(command: true, shift: true, key: "n")),
        (.command(.dismissAllToasts), KeyChord(command: true, shift: true, option: true, key: "n")),
    ]

    @MainActor
    static func typeableChords(canType: @MainActor (KeyChord) -> Bool = KeyboardLayout.canType) -> Set<KeyChord> {
        Set(former.map(\.chord).filter { canType($0) })
    }

    // A default that loses its chord is unbound, or each launch would report the conflict.
    static func linesKeepingFormer(in configText: String, typeable: Set<KeyChord>) -> [KeybindLine] {
        var named: Set<KeyAction> = []
        var claimed: Set<KeyChord> = []
        for line in configText.split(whereSeparator: \.isNewline) {
            guard let entry = configEntry(line: String(line)) else { continue }
            switch entry.key {
            case "keybind":
                switch KeybindLine.parse(entry.value) {
                case .bind(let action, let chord):
                    named.insert(action)
                    claimed.insert(chord)
                case .unbind(let action): named.insert(action)
                case nil: break
                }
            case "float":
                if let chord = ToolFloatConfig.fields(entry.value)["key"].flatMap(KeyChord.parse) {
                    claimed.insert(chord)
                }
            default: break
            }
        }
        let kept = former.filter {
            !named.contains($0.action) && !claimed.contains($0.chord) && typeable.contains($0.chord)
        }
        named.formUnion(kept.map(\.action))
        let losers = kept.compactMap { DefaultShortcuts.map[$0.chord] }.filter { !named.contains($0) }
        return kept.map { .bind($0.action, $0.chord) } + losers.map { .unbind($0) }
    }

    static func changes(
        for configText: String, typeable: Set<KeyChord>, keymap: Keymap
    ) -> [ShortcutChange] {
        linesKeepingFormer(in: configText, typeable: typeable).map { line in
            switch line {
            case .bind(let action, let chord):
                return ShortcutChange(action: action, old: chord, new: keymap.chords(of: action).first)
            case .unbind(let action):
                return ShortcutChange(action: action, old: nil, new: keymap.chords(of: action).first)
            }
        }
    }

    // The notice stays up behind the card, so Escape leaves the question open.
    @MainActor
    static func offer(
        _ content: ToastContent, for configText: String, in window: WindowController, onAnswer: @escaping () -> Void
    ) {
        let toasts = window.toasts
        let shown = toasts.showDismissible(content) { [weak window] dismiss in
            let useNew = {
                dismiss()
                onAnswer()
            }
            return actions(
                useNew: useNew,
                review: {
                    guard let window, window.modal == nil, !window.isConfirmOpen else { return NSSound.beep() }
                    let changes = changes(
                        for: configText, typeable: typeableChords(), keymap: LoadedConfig.current.keymap)
                    let prompt = prompt(changes) {
                        dismiss()
                        keepFormer { failure in
                            if let failure { toasts.show(failure) } else { onAnswer() }
                        }
                    }
                    window.forms.presentConfirm(prompt, onConfirm: useNew)
                })
        }
        let dismiss = shown.onClose
        shown.onClose = {
            dismiss?()
            onAnswer()
        }
    }

    @MainActor
    static func actions(useNew: @escaping () -> Void, review: @escaping () -> Void) -> [ToastAction] {
        [
            ToastAction(title: "Review…", kind: .cancel, run: review),
            ToastAction(title: "Use New Shortcuts", kind: .primary, run: useNew),
        ]
    }

    @MainActor
    static func prompt(_ changes: [ShortcutChange], keepOld: @escaping () -> Void) -> ConfirmPrompt {
        ConfirmPrompt(
            title: toast.title, body: .shortcuts(changes), cancelLabel: "Keep Old Shortcuts",
            onCancelButton: keepOld, confirmLabel: "Use New Shortcuts", start: .onConfirm, confirmVariant: .primary)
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
    static let toast = ToastContent(
        variant: .info, title: "Default Shortcuts Changed",
        message: "Some shortcuts have new keys.\nThe ones you set are unchanged.")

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
        toast: MovedShortcuts.toast,
        asksUntilAnswered: true,
        isHeld: { !MovedShortcuts.linesKeepingFormer(in: $0, typeable: MovedShortcuts.typeableChords()).isEmpty })
}
