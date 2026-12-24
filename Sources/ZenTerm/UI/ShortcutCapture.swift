import AppKit

final class ShortcutCapture {
    enum Verdict: Equatable {
        case preview(String)
        case cancel
        case clear
        case refuse(String)
        case conflict(Chord, ReservedChord)
        case take(Chord, ReservedChord)
        case accept(Chord)
    }

    static let unavailableMessage = "Shortcut capture is unavailable."
    static let requiredMessage = "A tool float needs a shortcut."
    static let unwritableMessage = "This key can't be a shortcut."

    static func takenMessage(_ chord: Chord, by owner: ReservedChord) -> String {
        "\(chord.displayGlyph) is already bound to \(CommandCatalog.title(for: owner))."
    }

    static func canDisplace(_ owner: ReservedChord) -> Bool {
        guard case .toggleToolFloat(let id) = owner else { return true }
        return ToolFloat.isBuiltIn(id)
    }

    private let capturer: KeybindCapturing?
    private(set) var bubble: KeybindHintBubble?
    private var backdrop: NSView?
    private var dismissObservers: [NSObjectProtocol] = []
    private var closeTimer: DispatchWorkItem?
    private var listen: (() -> Void)?
    /// Every window shares one capturer, so a capture ends only listening it started.
    private var isListening = false
    private var pendingConflict: (Chord, ReservedChord)?

    init(capturer: KeybindCapturing?) {
        self.capturer = capturer
    }

    var isAvailable: Bool { capturer != nil }

    // Forward-delete always clears: `Chord` has no name for ⌦, so a recorded one could not reach the config.
    static func judge(
        _ event: NSEvent, ownAction: ReservedChord?, keymap: [Chord: ReservedChord],
        canRemove: Bool = true, canTake: Bool = true, pending: (Chord, ReservedChord)? = nil
    ) -> Verdict? {
        if event.type == .flagsChanged { return .preview(Chord.modifierGlyph(event.modifierFlags)) }
        switch KeyboardFocus.key(for: event) {
        case .escape: return .cancel
        case .activate:
            guard KeyboardFocus.isReturn(event), let pending else { break }
            return .take(pending.0, pending.1)
        case .delete where event.keyCode == forwardDeleteKeyCode || KeyboardFocus.isUnmodified(event):
            return canRemove ? .clear : .refuse(requiredMessage)
        default: break
        }
        guard let chord = Chord(event: event) else { return nil }
        let otherBindings = keymap.filter { $0.key != chord }
        if let refusal = refusal(of: chord, ownAction: ownAction, keymap: otherBindings) {
            return .refuse(refusal)
        }
        if let owner = keymap[chord], owner != ownAction {
            return canTake && canDisplace(owner) ? .conflict(chord, owner) : .refuse(takenMessage(chord, by: owner))
        }
        return .accept(chord)
    }

    private static let forwardDeleteKeyCode: UInt16 = 117

    static func refusal(
        of chord: Chord, ownAction: ReservedChord?, keymap: [Chord: ReservedChord]
    ) -> String? {
        guard chord.command || chord.shift || chord.option || chord.control else {
            return "Add at least one modifier (⌘ ⇧ ⌥ ⌃)."
        }
        guard Chord.parse(chord.configToken) == chord else { return unwritableMessage }
        if let menuItem = MenuShortcuts.owner(of: chord) {
            return "\(chord.displayGlyph) is the \(menuItem) menu shortcut."
        }
        if let owner = keymap[chord], owner != ownAction {
            return takenMessage(chord, by: owner)
        }
        return nil
    }

    func begin(
        over host: NSView?, near anchor: NSView, placement: ListPopover.Placement = .besideAnchor,
        ownAction: ReservedChord?, canRemove: Bool = true, canTake: Bool = true,
        configure: (KeybindHintBubble) -> Void = { _ in }, onDismiss: @escaping () -> Void,
        onVerdict: @escaping (Verdict) -> Void
    ) {
        closeTimer?.cancel()
        hideHint()
        if let host {
            showHint(
                over: host, near: anchor, placement: placement, canRemove: canRemove, configure: configure,
                onDismiss: onDismiss)
        }
        let listen = { [weak self] in
            guard let self else { return }
            self.isListening = true
            self.capturer?.beginCapture { [weak self] event in
                guard let self,
                    let verdict = Self.judge(
                        event, ownAction: ownAction, keymap: GeneralConfig.current.keymap, canRemove: canRemove,
                        canTake: canTake, pending: self.pendingConflict)
                else { return }
                self.apply(verdict, then: onVerdict)
            }
        }
        self.listen = listen
        listen()
    }

    private func apply(_ verdict: Verdict, then onVerdict: (Verdict) -> Void) {
        switch verdict {
        case .preview(let glyph):
            if let pendingConflict {
                bubble?.setPreview(pendingConflict.0.displayGlyph)
            } else {
                bubble?.setPreview(glyph)
            }
        case .refuse(let reason):
            pendingConflict = nil
            showRefusal(reason)
        case .conflict(let chord, let owner):
            pendingConflict = (chord, owner)
            bubble?.setPreview(chord.displayGlyph)
            let keepsOtherShortcuts = GeneralConfig.current.keymap.contains {
                $0.value == owner && $0.key != chord
            }
            bubble?.showConflict(chord: chord, owner: owner, keepsOtherShortcuts: keepsOtherShortcuts)
        case .take(let chord, let owner):
            pendingConflict = nil
            onVerdict(.take(chord, owner))
        case .accept(let chord):
            pendingConflict = nil
            bubble?.setPreview(chord.displayGlyph)
            bubble?.clearError()
            onVerdict(verdict)
        case .cancel, .clear:
            onVerdict(verdict)
        }
    }

    func stopListening() {
        closeTimer?.cancel()
        guard isListening else { return }
        isListening = false
        capturer?.endCapture()
    }

    func listenAgain(after reason: String) -> Bool {
        guard let listen, capturer?.isCapturing == false else { return false }
        pendingConflict = nil
        showRefusal(reason)
        listen()
        return true
    }

    private func showRefusal(_ reason: String) {
        bubble?.setPreview("")
        bubble?.showError(reason)
    }

    func end() {
        pendingConflict = nil
        stopListening()
        hideHint()
    }

    func acknowledge(
        _ chord: Chord, note: String, for linger: TimeInterval = Motion.Linger.ack, onClose: @escaping () -> Void
    ) {
        bubble?.setPreview(chord.displayGlyph)
        bubble?.showSuccess(note)
        let close = DispatchWorkItem { [weak self] in
            self?.hideHint()
            onClose()
        }
        closeTimer = close
        DispatchQueue.main.asyncAfter(deadline: .now() + linger, execute: close)
    }

    private func showHint(
        over host: NSView, near anchor: NSView, placement: ListPopover.Placement, canRemove: Bool,
        configure: (KeybindHintBubble) -> Void, onDismiss: @escaping () -> Void
    ) {
        let backdrop = BackdropView(onClick: onDismiss)
        backdrop.frame = host.bounds
        backdrop.autoresizingMask = [.width, .height]
        host.addSubview(backdrop)
        self.backdrop = backdrop
        let bubble = KeybindHintBubble(canRemove: canRemove)
        configure(bubble)
        host.addSubview(bubble)
        self.bubble = bubble
        bubble.place(near: anchor, placement: placement)
        guard let window = host.window else { return }
        dismissObservers = HoverCardView.windowDismissObservers(in: window, onDismiss: onDismiss)
    }

    private func hideHint() {
        listen = nil
        for dismissObserver in dismissObservers { NotificationCenter.default.removeObserver(dismissObserver) }
        dismissObservers = []
        bubble?.removeFromSuperview()
        bubble = nil
        backdrop?.removeFromSuperview()
        backdrop = nil
    }
}
