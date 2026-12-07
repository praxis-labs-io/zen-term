import AppLog
import Foundation
import Sparkle

extension Notification.Name {
    static let appUpdateDidChange = Notification.Name("ZenTerm.appUpdateDidChange")
}

// The app's one update state, held apart from the card that shows it and from Sparkle's single-use reply.
@MainActor
final class AppUpdate {
    typealias Reply = @Sendable (SPUUserUpdateChoice) -> Void

    struct Release: Equatable {
        let version: String
        let notes: [String]
        let notesURL: URL?
        let isCritical: Bool
    }

    enum Status: Equatable {
        case available(Release)
        case downloading(Release?, fraction: Double?)
        case ready(Release)
        case upToDate
        case couldNotCheck

        var release: Release? {
            switch self {
            case .available(let release), .ready(let release): return release
            case .downloading(let release, _): return release
            case .upToDate, .couldNotCheck: return nil
            }
        }
    }

    private(set) var status: Status?
    private(set) var isInFlight = false

    private var reply: Reply?
    private var release: Release?
    // Unlike a reply, Sparkle's quit retry may be called any number of times, and it outlives Later.
    private var quitRetry: (release: Release, retry: () -> Void)?

    func found(_ release: Release, stage: SPUUserUpdateStage, reply: @escaping Reply) {
        self.release = release
        self.reply = reply
        set(stage == .notDownloaded ? .available(release) : .ready(release), inFlight: true)
    }

    func downloading(fraction: Double?) {
        reply = nil
        set(.downloading(release, fraction: fraction), inFlight: true)
    }

    func ready(reply: @escaping Reply) {
        self.reply = reply
        let release =
            release ?? Release(version: AppVersion.current, notes: [], notesURL: nil, isCritical: false)
        set(.ready(release), inFlight: true)
    }

    func installing(retryQuit: @escaping () -> Void) {
        reply = nil
        guard let release = status?.release else { return }
        quitRetry = (release, retryQuit)
    }

    func inFocus() {
        guard let quitRetry, status == nil else { return }
        Log.info("update offered again: Relaunch asks ZenTerm to quit", category: .update)
        release = quitRetry.release
        set(.ready(quitRetry.release), inFlight: true, keepingQuitRetry: true)
    }

    func notFound(userInitiated: Bool) {
        reply = nil
        set(userInitiated ? .upToDate : nil, inFlight: false)
    }

    func failed(userInitiated: Bool) {
        reply = nil
        set(userInitiated ? .couldNotCheck : nil, inFlight: false)
    }

    func installed() {
        reply = nil
        set(nil, inFlight: false)
    }

    // Sparkle ends every session here, also right after a not-found or error acknowledgement.
    func sessionEnded() {
        reply = nil
        let keeps: Bool
        switch status {
        case .upToDate, .couldNotCheck: keeps = true
        case .available, .downloading, .ready, nil: keeps = false
        }
        set(keeps ? status : nil, inFlight: false)
    }

    func answer(_ choice: SPUUserUpdateChoice) {
        if let reply {
            self.reply = nil
            Log.info("update choice forwarded to Sparkle: \(Self.label(choice))", category: .update)
            if choice == .dismiss { set(nil, inFlight: isInFlight) }
            reply(choice)
        } else if let quitRetry, choice == .install {
            Log.info("update relaunch retried: Sparkle asks ZenTerm to quit again", category: .update)
            quitRetry.retry()
        } else if quitRetry != nil, choice == .dismiss {
            Log.info("update put off: it installs at the next quit and reopens ZenTerm", category: .update)
            set(nil, inFlight: isInFlight, keepingQuitRetry: true)
        } else {
            Log.info("update choice ignored, no live reply: \(Self.label(choice))", category: .update)
        }
    }

    private func set(_ status: Status?, inFlight: Bool, keepingQuitRetry: Bool = false) {
        if !keepingQuitRetry { quitRetry = nil }
        if status == nil { release = nil }
        self.status = status
        isInFlight = inFlight
        NotificationCenter.default.post(name: .appUpdateDidChange, object: self)
    }

    private static func label(_ choice: SPUUserUpdateChoice) -> String {
        switch choice {
        case .install: return "install"
        case .dismiss: return "dismiss"
        case .skip: return "skip"
        @unknown default: return "unknown"
        }
    }
}
