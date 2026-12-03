import Foundation
import Sparkle

extension Notification.Name {
    static let updateFlowDidChange = Notification.Name("ZenTerm.updateFlowDidChange")
}

// The offer the card and the notes page show, and the user's answers to it.
@MainActor
final class UpdateFlow {
    let appUpdate: AppUpdate
    private var observer: NSObjectProtocol?

    init(appUpdate: AppUpdate) {
        self.appUpdate = appUpdate
        observer = NotificationCenter.default.addObserver(
            forName: .appUpdateDidChange, object: appUpdate, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.announce() }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    var status: AppUpdate.Status? { appUpdate.status }

    // Up to date and couldn't check are toasts, so only an offer reaches the card and pages.
    var offer: AppUpdate.Status? {
        switch appUpdate.status {
        case .available, .downloading, .ready: return appUpdate.status
        case .upToDate, .couldNotCheck, nil: return nil
        }
    }

    func install() { appUpdate.answer(.install) }

    func skip() { appUpdate.answer(.skip) }

    func later() { appUpdate.answer(.dismiss) }

    private func announce() {
        NotificationCenter.default.post(name: .updateFlowDidChange, object: self)
    }
}
