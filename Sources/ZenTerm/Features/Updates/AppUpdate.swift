import AppLog
import Foundation
import Sparkle

extension Notification.Name {
    static let appUpdateDidChange = Notification.Name("ZenTerm.appUpdateDidChange")
}

// What a retry needs of the updater: a check starts only once the session before it has closed.
protocol UpdateChecker: AnyObject {
    var sessionInProgress: Bool { get }
    func checkForUpdates()
}

// The app's one update state, held apart from the card that shows it and from Sparkle's single-use replies.
final class AppUpdate {
    typealias Reply = @Sendable (SPUUserUpdateChoice) -> Void

    struct Release: Equatable {
        let version: String
        let notes: [ReleaseNote]
        let notesURL: URL?
        let isCritical: Bool
    }

    enum Status: Equatable {
        case available(Release)
        case downloading(Release?, fraction: Double?)
        case preparing(Release?, fraction: Double?)
        case ready(Release?)
        case failed(Release?)
        case retrying(Release?)
        case upToDate
        case couldNotCheck

        var release: Release? {
            switch self {
            case .available(let release): return release
            case .downloading(let release, _), .preparing(let release, _): return release
            case .ready(let release), .failed(let release), .retrying(let release): return release
            case .upToDate, .couldNotCheck: return nil
            }
        }
    }

    enum Failure {
        case attempt, retryCheck, userCheck, backgroundCheck
    }

    private(set) var status: Status?
    weak var checker: (any UpdateChecker)?

    private var reply: (stage: SPUUserUpdateStage, send: Reply)?
    // Unlike a reply, Sparkle's quit retry may be called any number of times.
    private var quitRetry: (() -> Void)?
    // Sparkle's own check flag is spent once an offer shows, so a failure after Update is told apart by this.
    private var isAttempt = false
    private var retryCheckStarted = false

    func found(_ release: Release, stage: SPUUserUpdateStage, reply: @escaping Reply) {
        let resumes = resumesRetry(with: release, stage: stage)
        self.reply = (stage, reply)
        isAttempt = false
        if resumes {
            Log.info("update retry resumes \(release.version)", category: .update)
            sendInstall(for: release)
        } else {
            set(stage == .notDownloaded ? .available(release) : .ready(release))
        }
    }

    func downloading(fraction: Double?) {
        reply = nil
        isAttempt = true
        set(.downloading(status?.release, fraction: fraction))
    }

    func preparing(fraction: Double?) {
        reply = nil
        isAttempt = true
        set(.preparing(status?.release, fraction: fraction))
    }

    func ready(reply: @escaping Reply) {
        self.reply = (.installing, reply)
        set(.ready(status?.release))
    }

    func installing(retryQuit: @escaping () -> Void) {
        reply = nil
        set(.ready(status?.release))
        quitRetry = retryQuit
    }

    // Returns whether the person asked, so the result is theirs to hear.
    func notFound(userInitiated: Bool) -> Bool {
        let isRetry = if case .retrying = status { true } else { false }
        let isReported = userInitiated || isRetry
        clear(to: isReported ? .upToDate : nil)
        return isReported
    }

    func failed(userInitiated: Bool) -> Failure {
        reply = nil
        if case .retrying(let release) = status {
            set(.failed(release))
            return .retryCheck
        }
        if isAttempt {
            isAttempt = false
            set(.failed(status?.release))
            return .attempt
        }
        let failure: Failure = userInitiated ? .userCheck : .backgroundCheck
        if case .failed = status { return failure }
        set(userInitiated ? .couldNotCheck : nil)
        return failure
    }

    func installed() { clear(to: nil) }

    // Sparkle dismisses every session it showed, also right after a not-found or error acknowledgement.
    func sessionDismissed() {
        switch status {
        case .upToDate, .couldNotCheck, .failed: return
        case .retrying(let release):
            if retryCheckStarted { set(.failed(release)) }
        case .available, .downloading, .preparing, .ready, nil: clear(to: nil)
        }
    }

    func sessionChanged() { startRetryCheck() }

    func install() {
        if reply != nil {
            sendInstall(for: status?.release)
        } else if let quitRetry {
            Log.info("update relaunch retried: Sparkle asks ZenTerm to quit again", category: .update)
            quitRetry()
        } else {
            Log.info("update install ignored, no live reply", category: .update)
        }
    }

    func skip() {
        guard let reply, case .available(let release) = status, !release.isCritical else {
            return Log.info("update skip ignored, no offer to skip", category: .update)
        }
        Log.info("update skipped: \(release.version)", category: .update)
        clear(to: nil)
        reply.send(.skip)
    }

    func retry() {
        guard case .failed(let release) = status else {
            return Log.info("update retry ignored, no failure to retry", category: .update)
        }
        Log.info("update retry requested", category: .update)
        retryCheckStarted = false
        set(.retrying(release))
        startRetryCheck()
    }

    private func startRetryCheck() {
        guard case .retrying = status, !retryCheckStarted, let checker, !checker.sessionInProgress else { return }
        retryCheckStarted = true
        Log.info("update retry checks again", category: .update)
        checker.checkForUpdates()
    }

    // Installing here means quitting ZenTerm, which a retry of the download never asked for.
    private func resumesRetry(with release: Release, stage: SPUUserUpdateStage) -> Bool {
        guard case .retrying(let failed?) = status else { return false }
        return failed.version == release.version && stage != .installing
    }

    // The status moves before the reply goes out, so a second window's click finds nothing to spend.
    private func sendInstall(for release: Release?) {
        guard let reply else { return }
        self.reply = nil
        isAttempt = true
        Log.info("update install sent to Sparkle", category: .update)
        switch reply.stage {
        case .notDownloaded: set(.downloading(release, fraction: nil))
        case .downloaded: set(.preparing(release, fraction: nil))
        default: break
        }
        reply.send(.install)
    }

    private func clear(to status: Status?) {
        reply = nil
        isAttempt = false
        set(status)
    }

    private func set(_ status: Status?) {
        quitRetry = nil
        self.status = status
        NotificationCenter.default.post(name: .appUpdateDidChange, object: self)
    }
}
