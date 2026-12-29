import AppLog
import ControlProtocol
import Foundation
import PageKit
import ServerKit

extension Notification.Name {
    static let pageHistoryDidClear = Notification.Name("ZenTerm.pageHistoryDidClear")
    static let pageHistoryFilesDidChange = Notification.Name("ZenTerm.pageHistoryFilesDidChange")
}

// The pages shown in any pane, newest first, kept in one file per build flavor since two builds would overwrite
// each other's.
@MainActor
final class PageHistory {
    static let limit = 200
    // A single-page app can set its next page's title before its URL, and a page can change its title every second.
    static let titleSettles: TimeInterval = 1

    static var persistent: PageHistory {
        PageHistory(
            file: ControlEndpoint.directory.appendingPathComponent("page-history.\(SocketFlavor.current).json"))
    }

    static var shared = PageHistory(file: nil)

    static func clearedToast(stored: Bool) -> ToastContent {
        stored
            ? ToastContent(
                variant: .positive, title: "Page History Cleared", message: "The address field lists no recent pages.")
            : ToastContent(
                variant: .warning, title: "Page History Not Cleared",
                message: "The history file did not save.\nRecent pages return when ZenTerm reopens.")
    }

    private(set) var pages: [RecentPage] = []
    // Kept in `pages`, since a branch switch or a mounted disk can bring a file back.
    private var missing: Set<URL> = []
    private var shownSinceCheck: Set<URL> = []
    private var needsCheck = false
    private(set) var checking: Task<Void, Never>?
    private let isMissing: @Sendable (URL) -> Bool
    private let file: URL?
    private let clock: MainClock
    private let shown = NSMapTable<AnyObject, NSString>.weakToStrongObjects()
    private var titles: [String: MainClock.Cancel] = [:]
    private var reading: Task<Void, Never>?
    private var saving: Task<Void, Never>?
    private var needsSave = false
    private var keepsStored = true
    // False while the file holds something older than `pages`, since the last write failed.
    private(set) var isStored = true

    // With no file, the history ends with the app.
    init(
        file: URL?, clock: MainClock = TimerClock(),
        isMissing: @escaping @Sendable (URL) -> Bool = PageHistory.isGone
    ) {
        self.file = file
        self.isMissing = isMissing
        self.clock = clock
        guard let file else { return }
        reading = Task {
            let stored = await Self.read(file)
            reading = nil
            if keepsStored { pages = Self.merged(pages + stored) }
            checkFiles()
            if needsSave { save() }
        }
    }

    // The pages whose files on this Mac were there at the last check. Another machine's files are not checked.
    var listed: [RecentPage] { pages.filter { $0.machine != nil || !missing.contains($0.address) } }

    // One check at a time, so a disk that does not answer holds one thread. A check asked for meanwhile runs after it.
    func checkFiles() {
        needsCheck = true
        guard checking == nil else { return }
        checking = Task {
            while needsCheck {
                needsCheck = false
                shownSinceCheck = []
                let files = pages.filter { $0.machine == nil }.compactMap(\.file)
                let found = await Self.missing(among: files, isMissing).subtracting(shownSinceCheck)
                guard found != missing else { continue }
                missing = found
                NotificationCenter.default.post(name: .pageHistoryFilesDidChange, object: self)
            }
            checking = nil
        }
    }

    func record(_ page: PageSurface) {
        guard !page.isLoading, page.failure == nil, let shown = page.history.first(where: { $0.offset == 0 })
        else { return }
        let recent = RecentPage(
            url: shown.url, file: shown.file, title: page.title, contentType: shown.contentType,
            machine: page.tunnel?.machine)
        record(recent, shownBy: page)
    }

    // A viewer still on the page it showed last refreshes its title, so a reload moves nothing to the top.
    // Nil is a page the history does not keep: the viewer has left its last one, and going back to that is a new visit.
    func record(_ page: RecentPage?, shownBy viewer: AnyObject) {
        guard let page else {
            let left = shown.object(forKey: viewer) as String?
            left.flatMap { titles.removeValue(forKey: $0) }?()
            return shown.removeObject(forKey: viewer)
        }
        if page.machine == nil, let file = page.file {
            missing.remove(file)
            shownSinceCheck.insert(file)
        }
        let last = shown.object(forKey: viewer) as String?
        for id in Set([last, page.id].compactMap { $0 }) { titles.removeValue(forKey: id)?() }
        shown.setObject(page.id as NSString, forKey: viewer)
        if last != page.id {
            pages = Self.merged([page] + pages)
            save()
        } else if pages.contains(where: { $0.id == page.id && $0 != page }) {
            titles[page.id] = clock.schedule(after: Self.titleSettles) { [weak self] in self?.refresh(page) }
        }
    }

    private func refresh(_ page: RecentPage) {
        titles[page.id] = nil
        guard let place = pages.firstIndex(where: { $0.id == page.id }) else { return }
        pages[place] = page
        save()
    }

    func clear() {
        pages = []
        keepsStored = false
        save()
        NotificationCenter.default.post(name: .pageHistoryDidClear, object: self)
    }

    var isSaved: Bool { reading == nil && saving == nil }

    func finishSaving() async {
        await reading?.value
        await saving?.value
    }

    private static func merged(_ pages: [RecentPage]) -> [RecentPage] {
        var seen: Set<String> = []
        return Array(pages.filter { seen.insert($0.id).inserted }.prefix(limit))
    }

    // One write at a time, each of the newest pages, and none before the stored ones are read.
    private func save() {
        guard let file else { return }
        needsSave = true
        guard reading == nil, saving == nil else { return }
        saving = Task {
            while needsSave {
                needsSave = false
                isStored = await Self.write(pages, to: file)
            }
            saving = nil
        }
    }

    @concurrent private static func read(_ file: URL) async -> [RecentPage] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        do {
            let stored = try JSONDecoder().decode([RecentPage].self, from: Data(contentsOf: file))
            return stored.compactMap {
                RecentPage(
                    url: $0.address, title: DisplayName.singleLine($0.title), contentType: $0.contentType,
                    machine: $0.machine)
            }
        } catch {
            Log.warning("PageHistory: could not read \(file.path): \(error)", category: .config)
            return []
        }
    }

    @concurrent private static func missing(
        among files: [URL], _ isMissing: @Sendable (URL) -> Bool
    ) async -> Set<URL> {
        Set(files.filter(isMissing))
    }

    // A file the app may not read, or whose disk fails, is still there.
    nonisolated static func isGone(_ file: URL) -> Bool {
        var info = stat()
        return stat(file.path, &info) != 0 && [ENOENT, ENOTDIR].contains(errno)
    }

    @concurrent private static func write(_ pages: [RecentPage], to file: URL) async -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(pages).write(to: file, options: .atomic)
            return true
        } catch {
            Log.warning("PageHistory: could not write \(file.path): \(error)", category: .config)
            return false
        }
    }
}
