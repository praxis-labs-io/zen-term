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
    private var canonicalByPath: [URL: URL] = [:]
    private var served: [URL: URL] = [:]
    private var serving: [URL: Task<URL, Error>] = [:]
    private var watches: [URL: Task<Void, Never>] = [:]
    private var stopping: [URL: Task<Void, Never>] = [:]
    private var stopWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    // A folder joins once its first stamp answers, since a change before that has nothing to differ from.
    private(set) var watchedFolders: Set<URL> = []

    func serve(_ path: URL, for page: ServedPage) async throws -> URL {
        let id = ObjectIdentifier(page)
        holders[id, default: Holder(page: page, folders: [])].folders.insert(path)
        let canonical: URL
        if let known = canonicalByPath[path] {
            canonical = known
        } else {
            canonical = await Self.canonicalFolder(path)
            guard holders[id]?.folders.contains(path) == true else { throw CancellationError() }
            canonicalByPath[path] = canonical
        }
        if let stop = stopping[canonical] { await stop.value }
        guard holders[id]?.folders.contains(path) == true else { throw CancellationError() }
        if let base = served[canonical] { return base }
        return try await requestFolder(canonical)
    }

    @concurrent private static func canonicalFolder(_ folder: URL) async -> URL {
        guard let resolved = realpath(folder.path, nil) else { return folder.standardizedFileURL }
        defer { free(resolved) }
        return URL(fileURLWithFileSystemRepresentation: resolved, isDirectory: true, relativeTo: nil)
    }

    private func requestFolder(_ folder: URL) async throws -> URL {
        if let existing = serving[folder] { return try await existing.value }
        guard let serveFolder else { throw NoServer() }
        let request = Task {
            defer { serving[folder] = nil }
            let base = try await serveFolder(folder)
            if stopping[folder] == nil {
                if isHeld(folder) {
                    let previous = served.updateValue(base, forKey: folder)
                    if previous == nil {
                        watches[folder] = watch(folder)
                    } else if previous != base {
                        notify(folder) { $0.servedFolderMoved($1, to: base) }
                    }
                } else {
                    stop(folder)
                }
            }
            return base
        }
        serving[folder] = request
        return try await request.value
    }

    func keep(_ folders: Set<URL>, for page: ServedPage) {
        let id = ObjectIdentifier(page)
        holders[id] = folders.isEmpty ? nil : Holder(page: page, folders: folders)
        let requested = Set(holders.values.filter { $0.page != nil }.flatMap(\.folders))
        canonicalByPath = canonicalByPath.filter { requested.contains($0.key) }
        for folder in Set(served.keys).union(serving.keys) where !isHeld(folder) {
            served[folder] = nil
            watches.removeValue(forKey: folder)?.cancel()
            watchedFolders.remove(folder)
            stop(folder)
        }
    }

    var servedFolders: Set<URL> { Set(served.keys) }

    private func isHeld(_ folder: URL) -> Bool {
        holders.values.contains { holder in
            holder.page != nil && holder.folders.contains { canonicalByPath[$0] == folder }
        }
    }

    private func notify(_ folder: URL, send: (ServedPage, URL) -> Void) {
        for holder in holders.values {
            guard let page = holder.page else { continue }
            for path in holder.folders where canonicalByPath[path] == folder { send(page, path) }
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
                    if since != nil, answer.changed { self?.notify(folder) { $0.servedFolderChanged($1) } }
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
        while !Task.isCancelled, isHeld(folder) {
            do {
                _ = try await requestFolder(folder)
                return !Task.isCancelled && isHeld(folder)
            } catch {
                let delay = serveAgainDelays[min(attempt, serveAgainDelays.count - 1)]
                attempt += 1
                try? await Task.sleep(for: delay)
            }
        }
        return false
    }

    private func stop(_ folder: URL) {
        guard stopping[folder] == nil, let stopServing else { return }
        let pendingServe = serving[folder]
        stopping[folder] = Task {
            _ = await pendingServe?.result
            do {
                try await stopServing(folder)
            } catch {
                Log.warning("could not stop serving \(folder.path): \(error)", category: .server)
            }
            stopping[folder] = nil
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
