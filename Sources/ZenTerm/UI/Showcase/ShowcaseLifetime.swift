import AppKit

// One lifetime per mounted composition, not per fixture. A return visit starts fresh work.
final class ShowcaseLifetime {
    let clock: MainClock
    var onInput: ((NSEvent) -> (() -> Void)?)?
    private var cleanup: [() -> Void] = []
    private(set) var isCancelled = false

    init(clock: MainClock) {
        self.clock = clock
    }

    func onCancel(_ cancel: @escaping () -> Void) {
        if isCancelled {
            cancel()
        } else {
            cleanup.append(cancel)
        }
    }

    func cancel() {
        guard !isCancelled else { return }
        isCancelled = true
        onInput = nil
        while let cancel = cleanup.popLast() { cancel() }
    }

    isolated deinit { cancel() }
}
