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

    var onNeedsFreshReply: () -> Void = {}

    private var reply: Reply?
    private var release: Release?
    private var answeredLater = false

    func found(_ release: Release, stage: SPUUserUpdateStage, reply: @escaping Reply) {
        self.release = release
        self.reply = reply
        answeredLater = false
        set(stage == .notDownloaded ? .available(release) : .ready(release), inFlight: true)
    }

    func downloading(fraction: Double?) {
        reply = nil
        set(.downloading(release, fraction: fraction), inFlight: true)
    }

    func ready(reply: @escaping Reply) {
        self.reply = reply
        answeredLater = false
        let release =
            release ?? Release(version: AppVersion.current, notes: [], notesURL: nil, isCritical: false)
        set(.ready(release), inFlight: true)
    }

    func notFound(userInitiated: Bool) {
        reply = nil
        set(userInitiated ? .upToDate : heldOffer, inFlight: false)
    }

    func failed(userInitiated: Bool) {
        reply = nil
        set(userInitiated ? .couldNotCheck : heldOffer, inFlight: false)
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
        case .available, .ready: keeps = answeredLater
        case .downloading, nil: keeps = false
        }
        set(keeps ? status : nil, inFlight: false)
    }

    func answer(_ choice: SPUUserUpdateChoice) {
        guard let reply else {
            guard choice == .install, !isInFlight else {
                Log.info("update choice ignored, no live reply: \(Self.label(choice))", category: .update)
                return
            }
            Log.info("update reply spent, checking again for a fresh one", category: .update)
            onNeedsFreshReply()
            return
        }
        self.reply = nil
        answeredLater = choice == .dismiss
        Log.info("update choice forwarded to Sparkle: \(Self.label(choice))", category: .update)
        reply(choice)
    }

    private var heldOffer: Status? {
        switch status {
        case .available, .ready: return isInFlight ? nil : status
        case .downloading, .upToDate, .couldNotCheck, nil: return nil
        }
    }

    private func set(_ status: Status?, inFlight: Bool) {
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
