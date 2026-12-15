import AppKit

// The cached image a page shows until it first paints, and the read of it that holds back the page's first load.
@MainActor
final class PageCover {
    private let frame: PageFrameView
    private(set) var view: PageCoverView?
    private var loading: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var finishedBehind = false
    private var hasPainted = false

    init(over frame: PageFrameView) {
        self.frame = frame
    }

    var isLoading: Bool { loading != nil }

    func prepare(
        reading image: @escaping @MainActor () async -> (image: CGImage, scale: CGFloat)?,
        then ready: @escaping @MainActor () -> Void
    ) {
        loading = Task { [weak self] in
            let cached = await image()
            guard let self, !Task.isCancelled else { return }
            self.loading = nil
            if let cached { self.show(cached.image, scale: cached.scale) }
            ready()
        }
    }

    func waitForLoad() async { await loading?.value }

    func show(_ image: CGImage, scale: CGFloat) {
        guard !hasPainted, view == nil, scale > 0 else { return }
        let view = PageCoverView(image, scale: scale)
        view.frame = frame.bounds
        view.autoresizingMask = [.width, .height]
        frame.addSubview(view)
        self.view = view
    }

    /// Takes the cover down for good, answering whether a finished load waited behind it.
    func remove() -> Bool {
        hasPainted = true
        view?.removeFromSuperview()
        view = nil
        timeout?.cancel()
        timeout = nil
        defer { finishedBehind = false }
        return finishedBehind
    }

    func committed() {
        finishedBehind = false
        timeout?.cancel()
        timeout = nil
    }

    // WebKit can finish without reporting a paint, so a finish behind the cover uncovers it a second later.
    func holdFinish(then uncover: @escaping @MainActor () -> Void) {
        finishedBehind = true
        timeout = Task {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            uncover()
        }
    }

    func end() {
        loading?.cancel()
        loading = nil
        timeout?.cancel()
        timeout = nil
    }
}
