import Foundation

extension AppDelegate {
    // A page that has not drawn within this keeps the image its last load left.
    private static let quitImagesBudget = Duration.milliseconds(500)

    // Before quit tears the panes down, each showing page keeps what it shows, so a relaunch can show it, and the page
    // history finishes its write.
    func keepPages(then completion: @escaping () -> Void) {
        let pages = windows.flatMap {
            $0.pages().compactMap { place in place.page.page.map { (token: place.page.token, page: $0) } }
        }
        let history = PageHistory.shared
        guard !pages.isEmpty || !history.isSaved else { return completion() }
        let store = PageImageStore.shared
        let finish = QuitStep(completion)
        Task {
            Task {
                try? await Task.sleep(for: Self.quitImagesBudget)
                finish.run()
            }
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await history.finishSaving() }
                for page in pages {
                    group.addTask { await store.keepImage(for: page.token, drawing: { await page.page.drawnImage() }) }
                }
            }
            finish.run()
        }
    }
}

// Runs once, for whichever of the saves and the budget ends first.
@MainActor
private final class QuitStep {
    private var action: (() -> Void)?

    init(_ action: @escaping () -> Void) {
        self.action = action
    }

    func run() {
        action?()
        action = nil
    }
}
