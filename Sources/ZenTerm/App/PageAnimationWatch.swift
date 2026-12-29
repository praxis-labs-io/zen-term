import AppKit
import PageKit

// Notes the first time a page's window stops being drawn, which stops the page's animations.
@MainActor
final class PageAnimationWatch {
    private let page: PageSurface
    private var observer: NSObjectProtocol?
    private var found: HiddenWindow?

    init(_ page: PageSurface) {
        self.page = page
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
    }

    func end() -> HiddenWindow? {
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
        return found
    }

    // macOS can hide a window before it posts the change, so a call looks once more while the page is still in it.
    func look() {
        guard found == nil, let window = page.window else { return }
        found = HiddenWindow(window)
    }
}
