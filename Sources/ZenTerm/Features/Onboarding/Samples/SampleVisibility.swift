import AppKit

// Says when a view goes out of sight or comes back: its window hidden or covered, or the page scrolled past it.
// The view's owner calls `attach` when its window changes and `refresh` when it lays out.
final class SampleVisibility {
    private(set) var isVisible = true
    private weak var view: NSView?
    private let onChange: (Bool) -> Void

    init(of view: NSView, onChange: @escaping (Bool) -> Void) {
        self.view = view
        self.onChange = onChange
    }

    func attach() {
        let center = NotificationCenter.default
        center.removeObserver(self)
        guard let view, let window = view.window else { return }
        center.addObserver(
            self, selector: #selector(refresh), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        if let clip = view.enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            clip.postsFrameChangedNotifications = true
            for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
                center.addObserver(self, selector: #selector(refresh), name: name, object: clip)
            }
        }
        refresh()
    }

    // A view not laid out yet has no size, and says nothing about whether it will show.
    @objc func refresh() {
        guard let view, let window = view.window, !view.bounds.isEmpty else { return }
        let shows = window.occlusionState.contains(.visible) && !view.visibleRect.isEmpty
        guard shows != isVisible else { return }
        isVisible = shows
        onChange(shows)
    }
}
