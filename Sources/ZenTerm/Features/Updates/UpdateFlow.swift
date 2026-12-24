import Foundation
import Sparkle

extension Notification.Name {
    static let updateFlowDidChange = Notification.Name("ZenTerm.updateFlowDidChange")
}

// The offer the card and the notes page show, and the user's answers to it.
final class UpdateFlow {
    let appUpdate: AppUpdate
    private var observer: NSObjectProtocol?
    private let presenters = NSHashTable<UpdatePresenter>.weakObjects()

    init(appUpdate: AppUpdate) {
        self.appUpdate = appUpdate
        observer = NotificationCenter.default.addObserver(
            forName: .appUpdateDidChange, object: appUpdate, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.announce() }
        }
    }

    isolated deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    var status: AppUpdate.Status? { appUpdate.status }

    // Up to date and couldn't check are toasts, so only an offer reaches the card and pages.
    var offer: AppUpdate.Status? {
        switch appUpdate.status {
        case .available, .downloading, .preparing, .ready, .failed, .retrying: return appUpdate.status
        case .upToDate, .couldNotCheck, nil: return nil
        }
    }

    var isDialogVisible: Bool { presenters.allObjects.contains { $0.isShowingDialog } }

    func add(_ presenter: UpdatePresenter) { presenters.add(presenter) }

    func install() { appUpdate.install() }

    func skip() { appUpdate.skip() }

    func retry() { appUpdate.retry() }

    private func announce() {
        NotificationCenter.default.post(name: .updateFlowDidChange, object: self)
    }
}
