import Foundation

// What the update dialog shows for an offer: the release, which rebuilds the notes, and the footer, which never does.
struct UpdateDialogContent: Equatable {
    enum Action: Equatable {
        case skip, later, update, relaunch, retry

        var title: String {
            switch self {
            case .skip: return "Skip This Version"
            case .later: return "Later"
            case .update: return "Update"
            case .relaunch: return "Relaunch"
            case .retry: return "Try Again"
            }
        }
    }

    enum Heading: Equatable {
        case highlights(version: String, title: String)
        case plain(String)

        var title: String {
            switch self {
            case .highlights(_, let title), .plain(let title): return title
            }
        }
    }

    struct Release: Equatable {
        let heading: Heading
        let notes: [ReleaseNote]
        let link: URL?

        init(_ release: AppUpdate.Release?) {
            notes = release?.notes ?? []
            link = release?.notesURL
            guard let release else {
                heading = .plain("ZenTerm Update")
                return
            }
            if release.isCritical {
                heading = .highlights(version: release.version, title: "Security Update")
            } else if release.notes.isEmpty {
                heading = .plain("ZenTerm \(release.version) Available")
            } else {
                heading = .highlights(version: release.version, title: "What's New")
            }
        }
    }

    struct Progress: Equatable {
        let phase: String
        let fraction: Double?
        var showsPercent = false

        var percent: String {
            guard showsPercent, let fraction else { return "" }
            return "\(Int((fraction * 100).rounded()))%"
        }
    }

    enum Footer: Equatable {
        case actions([Action], failure: String? = nil)
        case progress(Progress)
    }

    let release: Release
    let footer: Footer

    init?(_ offer: AppUpdate.Status?) {
        guard let offer else { return nil }
        release = Release(offer.release)
        switch offer {
        case .available(let release):
            footer = .actions(release.isCritical ? [.later, .update] : [.skip, .later, .update])
        case .downloading(_, let fraction):
            footer = .progress(Progress(phase: "Downloading", fraction: fraction, showsPercent: true))
        case .preparing(_, let fraction): footer = .progress(Progress(phase: "Preparing", fraction: fraction))
        case .retrying: footer = .progress(Progress(phase: "Checking", fraction: nil))
        case .ready: footer = .actions([.later, .relaunch])
        case .failed: footer = .actions([.later, .retry], failure: "Couldn't Download Update")
        case .upToDate, .couldNotCheck: return nil
        }
    }

    var actions: [Action] {
        guard case .actions(let actions, _) = footer else { return [] }
        return actions
    }
}
