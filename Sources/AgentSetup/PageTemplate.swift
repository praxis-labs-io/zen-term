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
            try files.copyItem(at: pages.appendingPathComponent(rawValue), to: staged)
            try files.copyItem(
                at: pages.appendingPathComponent(Self.kitFolder), to: staged.appendingPathComponent(Self.kitFolder))
            if drawsMarkdown {
                try files.copyItem(
                    at: pages.appendingPathComponent(Self.rendererFolder),
                    to: staged.appendingPathComponent(Self.copiedRendererFolder))
            }
            if isPrivate { try Self.makePrivate(staged) }
            try files.moveItem(at: staged, to: folder)
        } catch {
            try? files.removeItem(at: staged)
            if files.fileExists(atPath: folder.path) { throw .folderExists(folder.path) }
            throw .copyFailed(folder.path, error.localizedDescription)
        }
    }

    private static func makePrivate(_ folder: URL) throws {
        let files = FileManager.default
        for path in [folder.path] + (try files.subpathsOfDirectory(atPath: folder.path)).map({ "\(folder.path)/\($0)" })
        {
            var isDirectory: ObjCBool = false
            _ = files.fileExists(atPath: path, isDirectory: &isDirectory)
            try files.setAttributes([.posixPermissions: isDirectory.boolValue ? 0o700 : 0o600], ofItemAtPath: path)
        }
    }
}
