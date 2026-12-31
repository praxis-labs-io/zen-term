import AppKit
import ZenTermCore

final class ShortcutRecorder {
    typealias Save = (ShortcutWriter.Edit, KeyAction, @escaping ShortcutWriter.Completion) -> Void

    private struct Session {
        let action: KeyAction
        let namesDisplaced: Bool
        let onSaved: (ShortcutWriter.Edit, ShortcutWriter.Displacement?) -> Void
        let onFailedAfterClose: (ShortcutWriter.Failure) -> Void
        let onClose: () -> Void
    }

    private let capture: ShortcutCapture
    private let write: Save
    private var session: Session?
    private(set) var isSaving = false

    init(capturer: KeybindCapturing?, write: @escaping Save = { ShortcutWriter.save($0, to: $1, completion: $2) }) {
        capture = ShortcutCapture(capturer: capturer)
        self.write = write
    }

    var isAvailable: Bool { capture.isAvailable }
    var bubble: KeybindHintBubble? { capture.bubble }
    var isOpen: Bool { session != nil }

    func begin(
        over host: NSView?, near anchor: NSView, placement: ListPopover.Placement = .besideAnchor,
        action: KeyAction, namesDisplaced: Bool = false,
        onSaved: @escaping (ShortcutWriter.Edit, ShortcutWriter.Displacement?) -> Void,
        onFailedAfterClose: @escaping (ShortcutWriter.Failure) -> Void,
        onClose: @escaping () -> Void
    ) {
        guard !isSaving else { return }
        end()
        session = Session(
            action: action, namesDisplaced: namesDisplaced, onSaved: onSaved,
            onFailedAfterClose: onFailedAfterClose, onClose: onClose)
        capture.begin(
            over: host, near: anchor, placement: placement, ownAction: action,
            canRemove: ShortcutWriter.canRemove(action),
            configure: { bubble in
                bubble.setCanResetToDefault(ShortcutWriter.canReset(action, in: .current))
                bubble.onResetToDefault = { [weak self] in self?.record(.reset) }
            },
            onDismiss: { [weak self] in self?.end() },
            onVerdict: { [weak self] verdict in
                switch verdict {
                case .cancel: self?.end()
                case .clear: self?.record(.clear)
                case .accept(let chord): self?.record(.bind(chord))
                case .take(let chord, let owner): self?.record(.take(chord, from: owner))
                case .preview, .refuse, .conflict: break
                }
            })
    }

    func end() {
        guard let session else { return }
        self.session = nil
        capture.end()
        session.onClose()
    }

    func save(
        _ edit: ShortcutWriter.Edit, to action: KeyAction,
        completion: @escaping ShortcutWriter.Completion
    ) {
        saving({ write(edit, action, $0) }, completion: completion)
    }

    func resetAll(completion: @escaping ShortcutWriter.Completion) {
        saving({ ShortcutWriter.resetAll(completion: $0) }, completion: completion)
    }

    // Holds itself until the save answers, so a failure is reported after its owner has gone.
    private func saving(
        _ start: (@escaping ShortcutWriter.Completion) -> Void, completion: @escaping ShortcutWriter.Completion
    ) {
        guard !isSaving else { return }
        isSaving = true
        start { [self] result in
            self.isSaving = false
            completion(result)
        }
    }

    private func record(_ edit: ShortcutWriter.Edit) {
        guard let session, !isSaving else { return }
        capture.stopListening()
        save(edit, to: session.action) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let displaced): self.finish(edit, displaced: displaced, for: session)
            case .failure(let failure):
                if self.session != nil, self.capture.listenAgain(after: failure.message) { return }
                self.end()
                session.onFailedAfterClose(failure)
            }
        }
    }

    private func finish(_ edit: ShortcutWriter.Edit, displaced: ShortcutWriter.Displacement?, for session: Session) {
        let close = { [weak self] in self?.end() }
        switch edit {
        case .bind(let chord), .take(let chord, from: _):
            session.onSaved(edit, displaced)
            guard self.session != nil else { return }
            return capture.acknowledge(chord, note: "Shortcut saved.") { close() }
        default: break
        }
        guard session.namesDisplaced, let displaced, self.session != nil else {
            end()
            return session.onSaved(edit, displaced)
        }
        session.onSaved(edit, displaced)
        capture.acknowledge(
            displaced.chord, note: Self.displacementNote(displaced), for: Motion.Linger.notice
        ) { close() }
    }

    static func displacementNote(_ displaced: ShortcutWriter.Displacement) -> String {
        "Took \(displaced.chord.displayGlyph) from \(CommandCatalog.title(for: displaced.owner))."
    }
}
