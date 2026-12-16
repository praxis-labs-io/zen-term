import AppKit

final class ShortcutRecorder {
    typealias Save = (ShortcutWriter.Edit, KeyInterceptor.ReservedChord, @escaping ShortcutWriter.Completion) -> Void

    private struct Session {
        let action: KeyInterceptor.ReservedChord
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

    func begin(
        over host: NSView?, near anchor: NSView, action: KeyInterceptor.ReservedChord,
        onSaved: @escaping (ShortcutWriter.Edit, ShortcutWriter.Displacement?) -> Void,
        onFailedAfterClose: @escaping (ShortcutWriter.Failure) -> Void,
        onClose: @escaping () -> Void
    ) {
        guard !isSaving else { return }
        end()
        session = Session(
            action: action, onSaved: onSaved, onFailedAfterClose: onFailedAfterClose, onClose: onClose)
        capture.begin(
            over: host, near: anchor, ownAction: action,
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
                case .preview, .refuse: break
                }
            })
    }

    func end() {
        guard session != nil else { return }
        capture.end()
        close()
    }

    func save(
        _ edit: ShortcutWriter.Edit, to action: KeyInterceptor.ReservedChord,
        completion: @escaping ShortcutWriter.Completion
    ) {
        saving({ write(edit, action, $0) }, completion: completion)
    }

    func resetAll(completion: @escaping ShortcutWriter.Completion) {
        saving({ ShortcutWriter.resetAll(completion: $0) }, completion: completion)
    }

    private func saving(
        _ start: (@escaping ShortcutWriter.Completion) -> Void, completion: @escaping ShortcutWriter.Completion
    ) {
        guard !isSaving else { return }
        isSaving = true
        start { [weak self] result in
            guard let self else { return }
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
                guard self.session != nil else { return session.onFailedAfterClose(failure) }
                self.capture.listenAgain(after: failure.message)
            }
        }
    }

    private func finish(_ edit: ShortcutWriter.Edit, displaced: ShortcutWriter.Displacement?, for session: Session) {
        guard case .bind(let chord) = edit else {
            end()
            return session.onSaved(edit, displaced)
        }
        session.onSaved(edit, displaced)
        guard self.session != nil else { return }
        capture.acknowledge(chord, note: "Shortcut saved.") { [weak self] in self?.close() }
    }

    /// Leaves the capturer alone: by the time a saved recording closes, another window may be using it.
    private func close() {
        let closed = session
        session = nil
        closed?.onClose()
    }
}
