import Foundation
internal import ZenTermCore

/// The folder in `~/.zenterm/workspaces` that holds the work one workspace keeps on this machine. Every call blocks on disk.
public nonisolated struct WorkspaceStore: Sendable {
    public struct Page: Encodable, Equatable, Sendable {
        public let name: String
        public let path: String
    }

    public enum StoreError: Error, LocalizedError, Equatable, Sendable {
        case homeUnknown
        case blocked(String)
        case newerRecord(String)
        case unreadableRecord(String)
        case heldByAnother(String)
        case notWritten(String, reason: String)

        public var errorDescription: String? {
            switch self {
            case .homeUnknown:
                return "Your home folder could not be read, so there is nowhere to keep the page."
            case .blocked(let path):
                return "\(path) is a link or not the expected kind of file, so zen won't keep pages through it."
            case .newerRecord(let path):
                return "A newer ZenTerm wrote \(path), so this zen can't tell whose folder it is. Update ZenTerm."
            case .unreadableRecord(let path):
                return "\(path) doesn't say which workspace its folder belongs to. Fix or delete that file."
            case .heldByAnother(let path):
                return "\(path) belongs to another workspace."
            case .notWritten(let path, let reason):
                return "zen couldn't write \(path): \(reason)"
            }
        }
    }

    private struct Record: Codable {
        static let currentVersion = 1

        let version: Int
        let folder: String
    }

    private enum Holder {
        case nobody
        case owner
        case another
    }

    static let namespace = "workspaces"
    static let recordName = "workspace.json"
    private static let pagesName = "pages"
    private static let privateFolder: [FileAttributeKey: Any] = [.posixPermissions: 0o700]

    private let owner: URL
    private let home: URL

    /// `owner` is the folder `owner(of:among:)` answers.
    public init(owner: URL, home: URL) {
        self.owner = owner
        self.home = home
    }

    /// The folder that stands for the workspace holding `folder`: its repo's main checkout, or outside git the deepest
    /// of `entries` holding it, else `folder` itself. Blocks on git, and throws when git can't answer.
    public static func owner(of folder: URL, among entries: [Workspace]) throws -> URL {
        let held = try mainCheckout(holding: folder) ?? deepest(of: entries, holding: folder) ?? folder
        return URL(fileURLWithPath: FolderSpelling.resolvedFolder(held), isDirectory: true)
    }

    private static func mainCheckout(holding folder: URL) throws -> URL? {
        guard GitCommand.isAvailable else { return nil }
        let probe = GitRepo.probe(at: folder, on: .thisMac)
        if case .notARepo = probe { return nil }
        if let main = WorktreeStore.checkouts(of: folder, on: .thisMac).first { return main }
        if case .failed(let error) = probe { throw error }
        throw WorktreeStore.WorktreeError.notARepo(folder)
    }

    private static func deepest(of entries: [Workspace], holding folder: URL) -> URL? {
        let held = URL(fileURLWithPath: FolderSpelling.resolvedFolder(folder))
        return entries.map { URL(fileURLWithPath: FolderSpelling.resolvedFolder($0.path)) }
            .filter { GitRepo.isInside(held, $0) }
            .max { $0.path.count < $1.path.count }
    }

    /// The pages kept for the workspace, by name. Creates nothing.
    public func pages() throws -> [Page] {
        let store = try storeFolder()
        guard try isFolder(store, mayBeLink: true), try isFolder(namespaceFolder(in: store)) else { return [] }
        let pages = try folder(in: namespaceFolder(in: store)).appendingPathComponent(Self.pagesName)
        guard try isFolder(pages) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: pages.path).sorted()
            .filter { !$0.hasPrefix(".") && kind(of: pages.appendingPathComponent($0)) == .typeDirectory }
            .map { name in
                let page = pages.appendingPathComponent(name)
                let index = page.appendingPathComponent("index.html")
                return Page(name: name, path: kind(of: index) == .typeRegular ? index.path : page.path)
            }
    }

    /// The folder the workspace's pages go in. Creates it, and records the workspace as its owner, when it has neither.
    public func claimPagesFolder() throws -> URL {
        let store = try storeFolder()
        try makeFolder(store, mayBeLink: true)
        let namespace = namespaceFolder(in: store)
        try makeFolder(namespace)
        let folder = try locking(namespace) {
            let folder = try folder(in: namespace)
            if try holder(of: folder) != .owner { try record(in: folder) }
            return folder
        }
        let pages = folder.appendingPathComponent(Self.pagesName, isDirectory: true)
        try makeFolder(pages)
        return pages
    }

    private func storeFolder() throws -> URL {
        guard let store = WorktreeStore.zenTermHome(under: home) else { throw StoreError.homeUnknown }
        return store
    }

    private func namespaceFolder(in store: URL) -> URL {
        store.appendingPathComponent(Self.namespace, isDirectory: true)
    }

    // The suffixed folder is asked first, so a workspace that took one keeps it once the plain name is free.
    private func folder(in namespace: URL) throws -> URL {
        let suffixed = namespace.appendingPathComponent(WorktreeStore.directoryName(for: owner), isDirectory: true)
        let suffixedHolder = try holder(of: suffixed)
        if suffixedHolder == .owner { return suffixed }
        let plain = namespace.appendingPathComponent(
            WorktreeStore.slug(forText: owner.lastPathComponent), isDirectory: true)
        guard try holder(of: plain) == .another else { return plain }
        guard suffixedHolder == .nobody else { throw StoreError.heldByAnother(suffixed.path) }
        return suffixed
    }

    private func holder(of folder: URL) throws -> Holder {
        let file = folder.appendingPathComponent(Self.recordName)
        guard try isFolder(folder), let kind = kind(of: file) else { return .nobody }
        guard kind == .typeRegular else { throw StoreError.blocked(file.path) }
        let recorded = try recordedFolder(in: file)
        if recorded.path == owner.path { return .owner }
        return isGone(recorded) ? .nobody : .another
    }

    private func recordedFolder(in file: URL) throws -> URL {
        struct Version: Decodable { let version: Int }

        let decoder = JSONDecoder()
        guard let data = try? Data(contentsOf: file),
            let version = try? decoder.decode(Version.self, from: data).version
        else { throw StoreError.unreadableRecord(file.path) }
        guard version <= Record.currentVersion else { throw StoreError.newerRecord(file.path) }
        guard let record = try? decoder.decode(Record.self, from: data), record.folder.hasPrefix("/") else {
            throw StoreError.unreadableRecord(file.path)
        }
        return URL(fileURLWithPath: record.folder, isDirectory: true)
    }

    private func isGone(_ folder: URL) -> Bool {
        !FileManager.default.fileExists(atPath: folder.path)
            && WorktreeStore.isOnAPresentVolume(folder, on: .thisMac) && !mayBeUnmounted(folder)
    }

    // Linux keeps the folder a disk mounts on, empty, once the disk is unmounted. macOS removes it from /Volumes.
    private func mayBeUnmounted(_ folder: URL) -> Bool {
        #if os(Linux)
            let files = FileManager.default
            var parent = folder.deletingLastPathComponent()
            while parent.path != "/", !files.fileExists(atPath: parent.path) { parent.deleteLastPathComponent() }
            return (try? files.contentsOfDirectory(atPath: parent.path).isEmpty) != false
        #else
            return false
        #endif
    }

    private func record(in folder: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let contents = try encoder.encode(Record(version: Record.currentVersion, folder: owner.path))
        do {
            _ = try writeManagedFile(
                home: home.path, namespace: Self.namespace, folders: [folder.lastPathComponent], name: Self.recordName,
                contents: contents)
        } catch ManagedFileError.NotConfirmed {
            return
        } catch ManagedFileError.Blocked(let path) {
            throw StoreError.blocked(path)
        } catch ManagedFileError.NotWritten(let path, let reason) {
            throw StoreError.notWritten(path, reason: reason)
        } catch {
            throw StoreError.notWritten(
                folder.appendingPathComponent(Self.recordName).path, reason: error.localizedDescription)
        }
    }

    // Two workspaces of one name can claim it at once, and the record's writer lets the last one win.
    private func locking<Answer>(_ folder: URL, _ work: () throws -> Answer) throws -> Answer {
        let lock = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard lock >= 0 else { throw StoreError.notWritten(folder.path, reason: String(cString: strerror(errno))) }
        defer { close(lock) }
        guard flock(lock, LOCK_EX) == 0 else {
            throw StoreError.notWritten(folder.path, reason: String(cString: strerror(errno)))
        }
        return try work()
    }

    private func makeFolder(_ folder: URL, mayBeLink: Bool = false) throws {
        guard try !isFolder(folder, mayBeLink: mayBeLink) else { return }
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: false, attributes: Self.privateFolder)
        } catch {
            guard try !isFolder(folder, mayBeLink: mayBeLink) else { return }
            throw StoreError.notWritten(folder.path, reason: error.localizedDescription)
        }
    }

    // False when nothing is there. Only `~/.zenterm` itself may be a link, so the store can be on another volume.
    private func isFolder(_ folder: URL, mayBeLink: Bool = false) throws -> Bool {
        switch kind(of: folder) {
        case nil: return false
        case .typeDirectory: return true
        case .typeSymbolicLink where mayBeLink && kind(of: folder.resolvingSymlinksInPath()) == .typeDirectory:
            return true
        default: throw StoreError.blocked(folder.path)
        }
    }

    private func kind(of file: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: file.path))?[.type] as? FileAttributeType
    }
}
