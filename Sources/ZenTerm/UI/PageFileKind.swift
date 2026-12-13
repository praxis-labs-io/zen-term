import Foundation

// The kind of file a web pane shows, which picks its chip: by extension, else by the type the server sent.
nonisolated enum PageFileKind: Equatable {
    case markdown, html, json, image, video, document

    static func of(_ file: URL, contentType: String?) -> PageFileKind {
        byExtension[file.pathExtension.lowercased()] ?? contentType.map(of(contentType:)) ?? .document
    }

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
        "mp4": .video, "mov": .video, "webm": .video,
    ]
}
