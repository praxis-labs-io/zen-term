import AppLog
import Foundation
import PageKit

// One per app, so web panes in every window share a folder's server and its origin.
@MainActor
final class PageFolders: PageFolderServer {
    static let shared = PageFolders()

    struct NoServer: LocalizedError {
        var errorDescription: String? { "ZenTerm Server is not running." }
    }

    private struct Holder {
        weak var page: ServedPage?
        var folders: Set<URL>
    }

    // Each watch is one long call that the server answers early on a change.
    static let watchTimeout: TimeInterval = 30

    // A restarted server takes a moment to answer, and a folder held for good is worth asking for again and again.
    var serveAgainDelays: [Duration] = [.milliseconds(250), .milliseconds(500), .seconds(1), .seconds(2), .seconds(5)]

    var serveFolder: ((URL) async throws -> URL)?
    var stopServing: ((URL) async throws -> Void)?
    var watchFolder: ((URL, String?, TimeInterval) async throws -> (stamp: String, changed: Bool))?

    private var holders: [ObjectIdentifier: Holder] = [:]
    private var served: [URL: URL] = [:]
    private var watches: [URL: Task<Void, Never>] = [:]
    private var stopping: Set<UUID> = []
    private var stopWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    // A folder joins once its first stamp answers, since a change before that has nothing to differ from.
    private(set) var watchedFolders: Set<URL> = []

    func serve(_ folder: URL, for page: ServedPage) async throws -> URL {
        holders[ObjectIdentifier(page), default: Holder(page: page, folders: [])].folders.insert(folder)
        if let base = served[folder] { return base }
        guard let serveFolder else { throw NoServer() }
        let base = try await serveFolder(folder)
        if isHeld(folder) {
            if served[folder] == nil { watches[folder] = watch(folder) }
            served[folder] = base
        } else {
            stop(folder)
        }
        return base
    }

    func keep(_ folders: Set<URL>, for page: ServedPage) {
        let id = ObjectIdentifier(page)
        holders[id] = folders.isEmpty ? nil : Holder(page: page, folders: folders)
        for folder in served.keys where !isHeld(folder) {
            served[folder] = nil
            watches.removeValue(forKey: folder)?.cancel()
            watchedFolders.remove(folder)
            stop(folder)
        }
    }

    var servedFolders: Set<URL> { Set(served.keys) }

    private func isHeld(_ folder: URL) -> Bool { holders.values.contains { $0.folders.contains(folder) } }

    private func changed(_ folder: URL) {
        for holder in holders.values where holder.folders.contains(folder) {
            holder.page?.servedFolderChanged(folder)
        }
    }

    private func watch(_ folder: URL) -> Task<Void, Never> {
        Task { [weak self] in
            var since: String?
            while !Task.isCancelled, let watchFolder = self?.watchFolder {
                do {
                    let answer = try await watchFolder(folder, since, Self.watchTimeout)
                    guard !Task.isCancelled else { return }
                    if since == nil { self?.watchedFolders.insert(folder) }
                    if since != nil, answer.changed { self?.changed(folder) }
                    since = answer.stamp
                } catch {
                    guard !Task.isCancelled else { return }
                    Log.info("lost the watch on \(folder.path), serving it again: \(error)", category: .server)
                    self?.watchedFolders.remove(folder)
                    guard await self?.serveAgain(folder) == true else { return }
                    since = nil
                }
            }
        }
    }

    // A watch fails when the server restarted, and the new server serves the folder at another port and token.
    private func serveAgain(_ folder: URL) async -> Bool {
        var attempt = 0
        while !Task.isCancelled, isHeld(folder), let serveFolder {
            do {
                let base = try await serveFolder(folder)
                guard !Task.isCancelled, isHeld(folder) else { return false }
                if served[folder] != base {
                    served[folder] = base
                    moved(folder, to: base)
                }
                return true
            } catch {
                let delay = serveAgainDelays[min(attempt, serveAgainDelays.count - 1)]
                attempt += 1
                try? await Task.sleep(for: delay)
            }
        }
        return false
    }

    private func moved(_ folder: URL, to base: URL) {
        for holder in holders.values where holder.folders.contains(folder) {
            holder.page?.servedFolderMoved(folder, to: base)
        }
    }

    private func stop(_ folder: URL) {
        guard let stopServing else { return }
        let id = UUID()
        stopping.insert(id)
        Task {
            do {
                try await stopServing(folder)
            } catch {
                Log.warning("could not stop serving \(folder.path): \(error)", category: .server)
            }
            stopping.remove(id)
            if stopping.isEmpty {
                for waiter in stopWaiters.values { waiter.resume() }
                stopWaiters.removeAll()
            }
        }
    }

    // A quit ends each page, and the server keeps serving a folder whose stop never left before the app exited.
    func settleStops(within timeout: Duration) async {
        guard !stopping.isEmpty else { return }
        let id = UUID()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            stopWaiters[id] = done
            Task {
                try? await Task.sleep(for: timeout)
                stopWaiters.removeValue(forKey: id)?.resume()
            }
        }
    }
}
