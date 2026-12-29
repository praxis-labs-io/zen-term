import Foundation

// The kind of file a page shows, which picks its chip: by extension, else by the type the server sent.
nonisolated enum PageFileKind: Equatable {
    case markdown, html, json, image, video, document

    static func of(_ file: URL, contentType: String?) -> PageFileKind {
        byExtension[fileExtension(of: file.path)] ?? contentType.map(of(contentType:)) ?? .document
    }

    // Whether a page shows the file at `path` rather than downloading it, by its extension. A name with none, such as
    // `Makefile`, is taken for text.
    static func isShown(_ path: String) -> Bool {
        let ext = fileExtension(of: path)
        return ext.isEmpty || byExtension[ext] != nil || text.contains(ext)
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
        "avif": .image, "heic": .image,
        "mp4": .video, "mov": .video, "webm": .video,
        "txt": .document, "csv": .document, "tsv": .document,
        "pdf": .document, "mp3": .document, "wav": .document, "m4a": .document,
    ]

    // ZenTerm Server sends these as plain text once it reads that they are. An older one sends them as downloads.
    private static let text: Set = [
        "bash", "bat", "c", "cc", "cfg", "cjs", "clj", "cmake", "conf", "cpp", "cs", "css", "dart", "diff", "ex", "exs",
        "env", "fish", "go", "gradle", "graphql", "h", "hpp", "hs", "ini", "java", "js", "jsonc", "jsonl", "jsx", "kt",
        "less", "lock", "log", "lua", "m", "mjs", "mm", "patch", "php", "pl", "plist", "properties", "proto", "ps1",
        "py",
        "r", "rb", "rs", "rst", "sass", "scala", "scss", "sh", "sql", "swift", "tf", "toml", "ts", "tsx", "vim", "vue",
        "yaml", "yml", "zig", "zsh",
    ]
}
