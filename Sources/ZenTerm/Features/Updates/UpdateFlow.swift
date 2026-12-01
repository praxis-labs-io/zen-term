import Foundation
import Sparkle

extension Notification.Name {
    static let updateFlowDidChange = Notification.Name("ZenTerm.updateFlowDidChange")
}

// The user's answer to an update, carried past a spent Sparkle reply into the fresh check.
@MainActor
final class UpdateFlow {
    let appUpdate: AppUpdate
    private let check: () -> Void
    private(set) var isChecking = false
    private var installsAfterCheck = false
    private var observer: NSObjectProtocol?

    init(appUpdate: AppUpdate, check: @escaping () -> Void) {
        self.appUpdate = appUpdate
        self.check = check
        appUpdate.onNeedsFreshReply = { [weak self] in self?.checkAgain() }
        observer = NotificationCenter.default.addObserver(
            forName: .appUpdateDidChange, object: appUpdate, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.appUpdateDidChange() }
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

    func install() {
        if case .ready = appUpdate.status {
            appUpdate.answer(.install)
            return
        }
        installsAfterCheck = true
        appUpdate.answer(.install)
        if !isChecking { installsAfterCheck = false }
    }

    func relaunch() { appUpdate.answer(.install) }

    func later() { appUpdate.answer(.dismiss) }

    func skip() { appUpdate.answer(.skip) }

    private func checkAgain() {
        isChecking = true
        announce()
        check()
    }

    private func appUpdateDidChange() {
        if isChecking { settleCheck() }
        announce()
    }

    private func settleCheck() {
        guard appUpdate.isInFlight else {
            isChecking = false
            installsAfterCheck = false
            return
        }
        isChecking = false
        guard installsAfterCheck else { return }
        installsAfterCheck = false
        if case .available = appUpdate.status { appUpdate.answer(.install) }
    }

    private func announce() {
        NotificationCenter.default.post(name: .updateFlowDidChange, object: self)
    }
}
