import AppLog
import Foundation
import PageKit
import TerminalKit
import ZenTermCore

// One per app, so pages in every window share a folder's server and its origin.
@MainActor
final class PageFolders: PageFolderServer {
    static let shared = PageFolders()

    struct NoServer: LocalizedError {
        var errorDescription: String? { "ZenTerm Server is not running." }
    }

    // A folder on another machine is that machine's server's to serve, so the same path there is another folder.
    struct Folder: Hashable {
        let machine: String?
        let path: URL
    }

    private struct Holder {
        weak var page: ServedPage?
        var folders: Set<Folder>
    }

    // Each watch is one long call that the server answers early on a change.
    static let watchTimeout: TimeInterval = folderWatchTimeoutSeconds()

    var serveAgainDelay: (Int) -> Duration = { .milliseconds(Int(serveAgainDelayMs(attempt: UInt32($0)))) }

    var serveFolder: ((Folder) async throws -> URL)?
    var stopServing: ((Folder) async throws -> Void)?
    var watchFolder: ((Folder, String?, TimeInterval) async throws -> (stamp: String, changed: Bool))?

    private var holders: [ObjectIdentifier: Holder] = [:]
    private var canonicalByPath: [Folder: Folder] = [:]
    private var served: [Folder: URL] = [:]
    private var serving: [Folder: Task<URL, Error>] = [:]
    private var watches: [Folder: Task<Void, Never>] = [:]
    private var stopping: [Folder: Task<Void, Never>] = [:]
    private var returning: [Folder: Task<Void, Never>] = [:]
    private var stopWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    // A folder joins once its first stamp answers, since a change before that has nothing to differ from.
    private(set) var watchedFolders: Set<Folder> = []

    func serve(_ path: URL, on machine: String?, for page: ServedPage) async throws -> URL {
        let folder = Folder(machine: machine, path: path)
        let id = ObjectIdentifier(page)
        if holders[id]?.page !== page { holders[id] = Holder(page: page, folders: []) }
        holders[id]?.folders.insert(folder)
        let canonical: Folder
        if let known = canonicalByPath[folder] {
            canonical = known
        } else {
            canonical = await Self.canonicalFolder(folder)
            guard holders[id]?.folders.contains(folder) == true else { throw CancellationError() }
            canonicalByPath[folder] = canonical
        }
        if let stop = stopping[canonical] { await stop.value }
        guard holders[id]?.folders.contains(folder) == true else { throw CancellationError() }
        if let base = served[canonical] { return base }
        do {
            return try await requestFolder(canonical)
        } catch let refusal as PageFolderRefusal {
            awaitReturn(canonical)
            throw refusal
        }
    }

    // A missing or unreachable folder is asked for again while held, so its page loads once it is back.
    private func awaitReturn(_ folder: Folder) {
        guard returning[folder] == nil, isHeld(folder) else { return }
        returning[folder] = Task { [weak self] in
            var served = false
            while !served, !Task.isCancelled, self?.isHeld(folder) == true {
                served = await self?.serveAgain(folder) == true
            }
            guard let self, !Task.isCancelled else { return }
            self.returning[folder] = nil
            if served { self.notify(folder) { $0.servedFolderReturned($1) } }
        }
    }

    private static func refusal(for error: Error) -> Error {
        switch error as? TerminalServer.FolderRefusal {
        case .missing?: PageFolderRefusal.missing
        case .unreachable?: PageFolderRefusal.unreachable
        case nil: error
        }
    }

    @concurrent private static func canonicalFolder(_ folder: Folder) async -> Folder {
        guard folder.machine == nil else { return folder }
        guard let resolved = realpath(folder.path.path, nil) else {
            return Folder(machine: nil, path: folder.path.standardizedFileURL)
        }
        defer { free(resolved) }
        return Folder(
            machine: nil, path: URL(fileURLWithFileSystemRepresentation: resolved, isDirectory: true, relativeTo: nil))
    }

    private func requestFolder(_ folder: Folder) async throws -> URL {
        if let existing = serving[folder] { return try await existing.value }
        guard let serveFolder else { throw NoServer() }
        let request = Task {
            defer { serving[folder] = nil }
            let base: URL
            do {
                base = try await serveFolder(folder)
            } catch {
                throw Self.refusal(for: error)
            }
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

    func keep(_ paths: Set<URL>, for page: ServedPage) {
        let id = ObjectIdentifier(page)
        let machine = holders[id]?.folders.first?.machine
        let folders = Set(paths.map { Folder(machine: machine, path: $0) })
        holders[id] = folders.isEmpty ? nil : Holder(page: page, folders: folders)
        let requested = Set(holders.values.filter { $0.page != nil }.flatMap(\.folders))
        canonicalByPath = canonicalByPath.filter { requested.contains($0.key) }
        for folder in Array(returning.keys) where !isHeld(folder) {
            returning.removeValue(forKey: folder)?.cancel()
        }
        let held = requested.compactMap { canonicalByPath[$0]?.key }
        let active = Dictionary(Set(served.keys).union(serving.keys).map { ($0.key, $0) }) { first, _ in first }
        for key in unheldFolders(served: Array(active.keys), held: held) {
            guard let folder = active[key] else { continue }
            served[folder] = nil
            watches.removeValue(forKey: folder)?.cancel()
            watchedFolders.remove(folder)
            stop(folder)
        }
    }

    var servedFolders: Set<Folder> { Set(served.keys) }

    func folder(serving url: URL) -> (folder: URL, base: URL)? {
        let shown = url.absoluteString
        for (asked, canonical) in canonicalByPath where asked.machine == nil {
            if let base = served[canonical], shown.hasPrefix(base.absoluteString) { return (asked.path, base) }
        }
        return nil
    }

    private func isHeld(_ folder: Folder) -> Bool {
        holders.values.contains { holder in
            holder.page != nil && holder.folders.contains { canonicalByPath[$0] == folder }
        }
    }

    private func notify(_ folder: Folder, send: (ServedPage, URL) -> Void) {
        for holder in holders.values {
            guard let page = holder.page else { continue }
            for path in holder.folders where canonicalByPath[path] == folder { send(page, path.path) }
        }
    }

    private func watch(_ folder: Folder) -> Task<Void, Never> {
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
                    Log.info("lost the watch on \(folder.described), serving it again: \(error)", category: .server)
                    self?.watchedFolders.remove(folder)
                    guard await self?.serveAgain(folder) == true else { return }
                    since = nil
                }
            }
        }
    }

    // A watch fails when the server restarted, and the new server serves the folder at another port and token.
    private func serveAgain(_ folder: Folder) async -> Bool {
        var attempt = 0
        while !Task.isCancelled, isHeld(folder) {
            do {
                _ = try await requestFolder(folder)
                return !Task.isCancelled && isHeld(folder)
            } catch {
                let delay = serveAgainDelay(attempt)
                attempt += 1
                try? await Task.sleep(for: delay)
            }
        }
        return false
    }

    private func stop(_ folder: Folder) {
        guard stopping[folder] == nil, let stopServing else { return }
        let pendingServe = serving[folder]
        stopping[folder] = Task {
            _ = await pendingServe?.result
            do {
                try await stopServing(folder)
            } catch {
                Log.warning("could not stop serving \(folder.described): \(error)", category: .server)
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

extension PageFolders.Folder {
    fileprivate var described: String { machine.map { "\(path.path) on \($0)" } ?? path.path }

    // One string per folder, as the core compares them.
    fileprivate var key: String { "\(machine ?? "")\n\(path.path)" }
}
