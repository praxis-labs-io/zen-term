import Foundation

/// A page `zen page new` copies for an agent to fill in and open in a pane.
public enum PageTemplate: String, CaseIterable, Sendable {
    case tracker, spec, designs, phone, blank

    static let resourceFolder = "Pages"
    static let kitFolder = "kit"
    static let rendererFolder = "markdown"
    static let copiedRendererFolder = "vendor"

    public var summary: String {
        switch self {
        case .tracker: "Work in groups with one state per row, and counts that add themselves up."
        case .spec: "One Markdown document with contents, callouts, diagrams and code."
        case .designs: "Finished designs, all at a glance and one at a time with notes."
        case .phone: "One screen or site in Safari on an iPhone, with the bar that moves as it scrolls."
        case .blank: "An empty page in the theme with the shared parts, for a page none of these fits."
        }
    }

    var drawsMarkdown: Bool { self == .tracker || self == .spec }

    /// Copies the template, the kit and the Markdown renderer it draws with into `folder`, which must not exist.
    /// With `isPrivate`, only the user can read the copy.
    public func copy(
        to folder: URL, isPrivate: Bool = false, beside executable: URL? = Bundle.main.executableURL
    ) throws(PageTemplateError) {
        let files = FileManager.default
        guard !files.fileExists(atPath: folder.path) else { throw .folderExists(folder.path) }
        guard
            let pages = BundledAgentFiles.bundles(beside: executable)
                .map({ $0.resources.appendingPathComponent(Self.resourceFolder) })
                .first(where: { files.fileExists(atPath: $0.appendingPathComponent("\(rawValue)/index.html").path) })
        else { throw .notBundled }
        let staged = folder.deletingLastPathComponent()
            .appendingPathComponent(".\(folder.lastPathComponent).\(UUID().uuidString)")
        do {
            try files.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.write(pages.appendingPathComponent(rawValue), to: staged, isPrivate: isPrivate)
            try Self.write(
                pages.appendingPathComponent(Self.kitFolder), to: staged.appendingPathComponent(Self.kitFolder),
                isPrivate: isPrivate)
            if drawsMarkdown {
                try Self.write(
                    pages.appendingPathComponent(Self.rendererFolder),
                    to: staged.appendingPathComponent(Self.copiedRendererFolder), isPrivate: isPrivate)
            }
            try files.moveItem(at: staged, to: folder)
        } catch {
            try? files.removeItem(at: staged)
            if files.fileExists(atPath: folder.path) { throw .folderExists(folder.path) }
            throw .copyFailed(folder.path, error.localizedDescription)
        }
    }

    // Writes each file anew. On Linux Foundation's copy keeps the owner too, and only root may set one.
    private static func write(_ source: URL, to folder: URL, isPrivate: Bool) throws {
        let files = FileManager.default
        try files.createDirectory(
            at: folder, withIntermediateDirectories: false, attributes: isPrivate ? [.posixPermissions: 0o700] : nil)
        for name in try files.contentsOfDirectory(atPath: source.path) {
            let original = source.appendingPathComponent(name)
            let copy = folder.appendingPathComponent(name)
            if try original.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                try write(original, to: copy, isPrivate: isPrivate)
            } else {
                try Data(contentsOf: original).write(to: copy)
                if isPrivate { try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path) }
            }
        }
    }
}
