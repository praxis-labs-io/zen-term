import AppKit

// Settled once per main-thread turn, because a canvas rebuild takes every pane out of its window and puts it back.
@MainActor
final class SurfaceVisibility {
    private weak var view: NSView?
    private let report: (Bool) -> Void
    private var reported: Bool?
    private var isSettling = false
    private var observers: [NSObjectProtocol] = []

    init(of view: NSView, report: @escaping (Bool) -> Void) {
        self.view = view
        self.report = report
        let names = [
            NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification,
            NSApplication.didHideNotification, NSApplication.didUnhideNotification,
        ]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.changed() }
            }
        }
        changed()
    }

    isolated deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    func changed() {
        guard !isSettling else { return }
        isSettling = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.settle() }
        }
    }

    private func settle() {
        isSettling = false
        guard let view else { return }
        let inWindow = view.window.map { !$0.isMiniaturized } ?? false
        let shown = inWindow && !view.isHiddenOrHasHiddenAncestor && !NSApp.isHidden
        guard shown != reported else { return }
        reported = shown
        report(shown)
    }
}
