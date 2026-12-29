import Foundation

/// Which file a path link names. A compiler or grep prints `file:line:column`, and the terminal's link takes in the
/// numbers.
public enum LinkedFile {
    /// The paths a link to `path` can open, in the order to try them: as written, then without its line and column.
    public static func paths(namedBy path: String) -> [String] {
        let bare = path.replacing(#/(:\d+){1,2}$/#, with: "")
        return bare == path || bare.isEmpty ? [path] : [path, bare]
    }

    /// `path` without the line and column a link to it can end in.
    public static func unnumbered(_ path: String) -> String { paths(namedBy: path).last ?? path }

    /// The line a link to `path` ends with, nil when it names none.
    public static func line(namedBy path: String) -> Int? {
        guard paths(namedBy: path).count > 1, let match = path.firstMatch(of: #/:(\d+)(?::\d+)?$/#),
            let line = Int(match.1), line > 0
        else { return nil }
        return line
    }

    /// The first file on this Mac that `link` can open, or nil when none exists. Reads the disk, so call it off the
    /// main thread.
    public static func existing(_ link: URL) -> URL? {
        paths(namedBy: link.path).first { FileManager.default.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }
}
