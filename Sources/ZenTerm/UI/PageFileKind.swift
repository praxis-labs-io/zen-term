import Foundation

// The kind of file a page shows, which picks its chip: by extension, else by the type the server sent.
nonisolated enum PageFileKind: Equatable {
    case markdown, html, json, image, video, document

    static func of(_ file: URL, contentType: String?) -> PageFileKind {
        byExtension[fileExtension(of: file.path)] ?? contentType.map(of(contentType:)) ?? .document
    }

    // Whether a page shows the file at `path` rather than downloading it, by its extension.
    static func isShown(_ path: String) -> Bool {
        let ext = fileExtension(of: path)
        return byExtension[ext] != nil && !downloaded.contains(ext)
    }

    // An SVG shown on its own runs its scripts as an HTML page does.
    static func runsScripts(_ path: String) -> Bool { ["html", "htm", "svg"].contains(fileExtension(of: path)) }

    private static func fileExtension(of path: String) -> String { (path as NSString).pathExtension.lowercased() }

    private static func of(contentType: String) -> PageFileKind {
        let type = contentType.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        switch type.lowercased() {
        case "text/markdown", "text/x-markdown": return .markdown
        case "text/html", "application/xhtml+xml": return .html
        case "application/json": return .json
        case let image where image.hasPrefix("image/"): return .image
        case let video where video.hasPrefix("video/"): return .video
        default: return .document
        }
    }

    private static let byExtension: [String: PageFileKind] = [
        "md": .markdown, "markdown": .markdown,
        "html": .html, "htm": .html,
        "json": .json,
        "png": .image, "jpg": .image, "jpeg": .image, "gif": .image, "webp": .image, "svg": .image,
        "avif": .image,
        "mp4": .video, "mov": .video, "webm": .video,
        "txt": .document, "pdf": .document, "mp3": .document, "wav": .document,
    ]

    // ZenTerm Server names no type for these, so WebKit downloads them.
    private static let downloaded: Set = ["mov"]
}
