import Foundation
import Sparkle

extension Notification.Name {
    static let updateFlowDidChange = Notification.Name("ZenTerm.updateFlowDidChange")
}

// The user's answer to an update, carried past a spent Sparkle reply into the fresh check.
@MainActor
final class UpdateFlow {
    // What the user asked of an offer whose Sparkle reply was spent, answered once a fresh check offers it again.
    private enum Choice {
        case install
        case relaunch
        case skip
    }

    let appUpdate: AppUpdate
    private let check: () -> Void
    private(set) var isChecking = false
    private var pending: Choice?
    private var observer: NSObjectProtocol?

    init(appUpdate: AppUpdate, check: @escaping () -> Void) {
        self.appUpdate = appUpdate
        self.check = check
        appUpdate.onNeedsFreshReply = { [weak self] in self?.carry(.install) }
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
        if case .ready = appUpdate.status { return relaunch() }
        answer(.install, carrying: .install)
    }

    func relaunch() { answer(.install, carrying: .relaunch) }

    func skip() { answer(.skip, carrying: .skip) }

    func later() {
        pending = nil
        appUpdate.answer(.dismiss)
    }

    // A held offer (Later, then the session ended) has no reply to spend, so the choice waits for a fresh one.
    private var isHeld: Bool {
        guard !appUpdate.isInFlight else { return false }
        switch appUpdate.status {
        case .available, .ready: return true
        case .downloading, .upToDate, .couldNotCheck, nil: return false
        }
    }

    private func answer(_ reply: SPUUserUpdateChoice, carrying choice: Choice) {
        guard isHeld || isChecking else { return appUpdate.answer(reply) }
        carry(choice)
    }

    private func carry(_ choice: Choice) {
        pending = choice
        guard !isChecking else { return }
        isChecking = true
        announce()
        check()
    }

    private func appUpdateDidChange() {
        if isChecking { settleCheck() }
        announce()
    }

    private func settleCheck() {
        let choice = pending
        guard appUpdate.isInFlight else {
            isChecking = false
            pending = nil
            return
        }
        isChecking = false
        pending = nil
        switch (choice, appUpdate.status) {
        case (.install, .available), (.relaunch, .ready): appUpdate.answer(.install)
        case (.skip, .available), (.skip, .ready): appUpdate.answer(.skip)
        default: break
        }
    }

    private func announce() {
        NotificationCenter.default.post(name: .updateFlowDidChange, object: self)
    }
}
