import AppLog
import ControlProtocol
import Foundation
import ServerKit

// The pages every web pane has shown, newest first, kept in one file per build flavor since two builds would overwrite
// each other's.
@MainActor
final class PageHistory {
    static let limit = 200

    static var persistent: PageHistory {
        PageHistory(
            file: ControlEndpoint.directory.appendingPathComponent("page-history.\(SocketFlavor.current).json"))
    }

    static var shared = PageHistory(file: nil)

    static let clearedToast = ToastContent(
        variant: .positive, title: "Page History Cleared", message: "The address field lists no recent pages.")

    private(set) var pages: [RecentPage] = []
    private let file: URL?
    private let shown = NSMapTable<AnyObject, NSString>.weakToStrongObjects()
    private var reading: Task<Void, Never>?
    private var saving: Task<Void, Never>?
    private var needsSave = false
    private var keepsStored = true

    // With no file, the history ends with the app.
    init(file: URL?) {
        self.file = file
        guard let file else { return }
        reading = Task {
            let stored = await Self.read(file)
            reading = nil
            if keepsStored { pages = Self.merged(pages + stored) }
            if needsSave { save() }
        }
    }

    // A viewer still on the page it showed last refreshes its title, so a reload moves nothing to the top.
    func record(_ page: RecentPage, shownBy viewer: AnyObject) {
        let isVisit = shown.object(forKey: viewer) as String? != page.id
        shown.setObject(page.id as NSString, forKey: viewer)
        if isVisit {
            pages = Self.merged([page] + pages)
        } else {
            guard let place = pages.firstIndex(where: { $0.id == page.id }), pages[place] != page else { return }
            pages[place] = page
        }
        save()
    }

    func clear() {
        pages = []
        keepsStored = false
        save()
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
                await Self.write(pages, to: file)
            }
            saving = nil
        }
    }

    @concurrent private static func read(_ file: URL) async -> [RecentPage] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        do {
            return try JSONDecoder().decode([RecentPage].self, from: Data(contentsOf: file))
        } catch {
            Log.warning("PageHistory: could not read \(file.path): \(error)", category: .config)
            return []
        }
    }

    @concurrent private static func write(_ pages: [RecentPage], to file: URL) async {
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(pages).write(to: file, options: .atomic)
        } catch {
            Log.warning("PageHistory: could not write \(file.path): \(error)", category: .config)
        }
    }
}
