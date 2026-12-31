import Foundation
import ZenTermCore

/// Turns what a person or agent types into the URL a page loads.
public enum TypedAddress {
    private enum Reading {
        case page(URL)
        case search(URL)
    }

    /// The page `text` names, else a search for it. A relative file path resolves against `folder`. With `local` false the
    /// files are on another machine, so text shaped like a path names a file there, unchecked.
    public static func url(
        from text: String, folder: URL? = nil, local: Bool = true, requiringFile: Bool = false
    ) throws(PageRefusal) -> URL {
        switch try read(text, folder: folder, local: local, requiringFile: requiringFile) {
        case .page(let url), .search(let url): return url
        }
    }

    /// The page `text` names, as `url(from:folder:)` reads it, or nil when it names none and would run a search.
    public static func page(from text: String, folder: URL? = nil, local: Bool = true) throws(PageRefusal) -> URL? {
        guard case .page(let url) = try read(text, folder: folder, local: local, requiringFile: false) else {
            return nil
        }
        return url
    }

    private static func read(
        _ text: String, folder: URL?, local: Bool, requiringFile: Bool
    ) throws(PageRefusal) -> Reading {
        let files: PageFiles = local ? .here(home: NSHomeDirectory()) : .elsewhere(hasFolder: folder != nil)
        let typed = readTypedPage(text: text, files: files, requiresFile: requiringFile)
        if let path = typed.file {
            let file = local ? fileHere(path, in: folder) : fileElsewhere(path, in: folder)
            if let file { return .page(file.standardizedFileURL) }
        }
        if let url = typed.address.flatMap({ URL(string: $0) }) {
            if typed.needsHost, url.host(percentEncoded: false)?.isEmpty != false { throw .NoHost }
            return .page(url)
        }
        switch typed.otherwise {
        case .refused(let refusal): throw refusal
        case .search(let address):
            guard let url = URL(string: address) else { throw .Empty }
            return .search(url)
        }
    }

    private static func fileHere(_ path: String, in folder: URL?) -> URL? {
        let file = URL(fileURLWithPath: path, relativeTo: path.hasPrefix("/") ? nil : folder)
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder) && !isFolder.boolValue
            ? file : nil
    }

    private static func fileElsewhere(_ path: String, in folder: URL?) -> URL {
        let folder = path.hasPrefix("/") ? nil : folder.map { URL(fileURLWithPath: $0.path, isDirectory: true) }
        return URL(fileURLWithPath: path, relativeTo: folder)
    }
}
