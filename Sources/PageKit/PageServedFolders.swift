import Foundation

// The folders a page loads files from, each with the URL that serves it, and the holds the page keeps on them.
@MainActor
final class PageServedFolders {
    // Each folder this page loaded a file from, and the URL that serves it.
    private(set) var bases: [URL: URL] = [:]
    private var pending: (id: UUID, folders: Set<URL>)?
    // A folder refused as missing or out of reach stays held while its failure shows, so its server says when it is back.
    private var refused: URL?
    private let server: PageFolderServer?
    weak var page: PageSurface?

    init(server: PageFolderServer?) {
        self.server = server
    }

    var serves: Bool { server != nil }
    var isServing: Bool { pending != nil }

    func cancelServing() { pending = nil }

    /// The file `shown` serves from one of the folders, else nil.
    func file(at shown: URL) -> URL? {
        bases.lazy.compactMap { folder, base in Self.file(at: shown, under: base, in: folder) }.first
    }

    /// Serves the folder of `file`, then answers with the URL that serves it.
    func serve(
        _ file: URL, failed: @escaping @MainActor (URL, Error) -> Void, then loads: @escaping @MainActor (URL) -> Void
    ) {
        let folder = Self.folder(of: file)
        serve([folder], required: folder, failed: failed) { bases in
            guard let base = bases[folder] else { return }
            loads(Self.servedURL(of: file, in: folder, at: base))
        }
    }

    /// Serves the folders a restored page needs: the one `url` shows a file from, and with `history` every one it
    /// saved. Answers with the URL that serves `url`, nil for one not a file, and whether each saved folder kept its
    /// origin, as a saved history needs.
    func restore(
        _ url: URL, saved: [URL: URL], history: Bool, failed: @escaping @MainActor (URL, Error) -> Void,
        then restores: @escaping @MainActor (_ served: URL?, _ sameOrigins: Bool) -> Void
    ) {
        let current = url.isFileURL ? Self.servingFolder(of: url, among: saved.keys) : nil
        let folder = url.isFileURL ? current ?? Self.folder(of: url) : nil
        let requested = Set(history ? Array(saved.keys) : []).union(folder.map { [$0] } ?? [])
        bases = saved.filter { requested.contains($0.key) }
        guard server != nil, !requested.isEmpty else { return restores(nil, true) }
        serve(requested, required: folder, failed: failed) { bases in
            let served = folder.flatMap { folder in
                bases[folder].map { Self.servedURL(of: url, in: folder, at: $0) }
            }
            restores(served, saved.allSatisfy { bases[$0.key] == $0.value })
        }
    }

    /// Moves `folder` to `base`, answering with the URL now serving the file `shown` showed from it, else nil.
    func move(_ folder: URL, to base: URL, showing shown: URL?) -> URL? {
        guard let old = bases[folder], old != base else { return nil }
        bases[folder] = base
        guard pending == nil, let shown, let file = Self.file(at: shown, under: old, in: folder) else { return nil }
        return Self.servedURL(of: file, in: folder, at: base)
    }

    // A folder stays served while the page shows or can go back or forward to one of its files. A page that went to
    // a folder's served URL without asking for it holds that folder too, so a later launch serves it again.
    func keep(needed: [URL]) {
        bases = bases.filter { _, base in
            needed.contains { $0.absoluteString.hasPrefix(base.absoluteString) }
        }
        for url in needed { adoptFolder(serving: url) }
        releaseStaleHolds()
    }

    // A served page takes the theme, including one at another folder's address that it has yet to hold.
    func serves(_ url: URL) -> Bool {
        file(at: url) != nil || (page?.tunnel == nil && server?.folder(serving: url) != nil)
    }

    func hold(folderServing url: URL) {
        adoptFolder(serving: url)
        releaseStaleHolds()
    }

    private func adoptFolder(serving url: URL) {
        guard let server, page?.tunnel == nil,
            !bases.values.contains(where: { url.absoluteString.hasPrefix($0.absoluteString) }),
            let (folder, base) = server.folder(serving: url)
        else { return }
        bases[folder] = base
    }

    func releaseStaleHolds() {
        guard let page else { return }
        server?.keep(Set(bases.keys).union(pending?.folders ?? []).union([refused].compactMap { $0 }), for: page)
    }

    /// Holds `folder`, which the server refused, until `releaseRefused()`.
    func holdRefused(_ folder: URL) { refused = folder }

    /// Lets go of a refused folder once its failure no longer shows.
    func releaseRefused() {
        guard refused != nil else { return }
        refused = nil
        releaseStaleHolds()
    }

    func end() {
        pending = nil
        refused = nil
        bases.removeAll()
        guard let page else { return }
        server?.keep([], for: page)
    }

    private func serve(
        _ requested: Set<URL>, required: URL?, failed: @escaping @MainActor (URL, Error) -> Void,
        then loads: @escaping @MainActor ([URL: URL]) -> Void
    ) {
        guard let server else { return }
        let load = UUID()
        pending = (load, requested)
        Task { @MainActor [weak self] in
            guard let self, self.pending?.id == load else { return }
            var bases: [URL: URL] = [:]
            for folder in requested {
                do {
                    guard let page = self.page else { return }
                    let base = try await server.serve(folder, on: page.tunnel?.machine, for: page)
                    guard self.pending?.id == load else { return self.releaseStaleHolds() }
                    bases[folder] = base
                } catch {
                    guard self.pending?.id == load else { return self.releaseStaleHolds() }
                    guard folder == required else { continue }
                    self.pending = nil
                    return failed(folder, error)
                }
            }
            self.pending = nil
            self.bases = self.bases.filter { !requested.contains($0.key) }
            self.bases.merge(bases) { _, new in new }
            self.releaseStaleHolds()
            loads(bases)
        }
    }

    private static func folder(of file: URL) -> URL {
        file.hasDirectoryPath ? file : file.deletingLastPathComponent()
    }

    private static func servingFolder(of file: URL, among folders: Dictionary<URL, URL>.Keys) -> URL? {
        folders.filter { file.pathComponents.starts(with: $0.pathComponents) }
            .max { $0.pathComponents.count < $1.pathComponents.count }
    }

    private static func servedURL(of file: URL, in folder: URL, at base: URL) -> URL {
        file.pathComponents.dropFirst(folder.pathComponents.count).reduce(base) { url, component in
            url.appending(component: component)
        }
    }

    nonisolated static func file(at url: URL, under base: URL, in folder: URL) -> URL? {
        let shown = url.absoluteString
        guard shown.hasPrefix(base.absoluteString) else { return nil }
        let rest = shown.dropFirst(base.absoluteString.count).prefix { $0 != "?" && $0 != "#" }
        guard let path = String(rest).removingPercentEncoding, !path.hasPrefix("/"), !path.contains("\0")
        else { return nil }
        let components = path.split(separator: "/")
        guard components.allSatisfy({ $0 != "." && $0 != ".." }) else { return nil }
        return components.reduce(folder) { $0.appending(component: String($1)) }
    }
}
