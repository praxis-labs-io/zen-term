import Foundation

// A run pane's last output, saved once its program exits, since its pane closes with it.
enum RunOutput {
    static let savedLines = 2000
    static let kept = 64
    static let cutNotice = "Earlier output was not saved. This file holds the last 2,000 lines."

    static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ZenTerm/run-output", isDirectory: true)
    }

    // `read` is the terminal's last `savedLines + 1` lines, so one more than are kept says earlier ones were cut.
    static func save(_ read: String, token: Int, in folder: URL = folder) -> URL? {
        let file = folder.appendingPathComponent("\(Int(Date().timeIntervalSince1970 * 1000))-\(token).txt")
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let fd = open(file.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
            guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            try handle.write(contentsOf: Data(contents(of: read).utf8))
            try handle.close()
        } catch {
            return nil
        }
        prune(folder)
        return file
    }

    static func contents(of read: String) -> String {
        var lines = read.components(separatedBy: "\n")
        while let last = lines.last, last.allSatisfy(\.isWhitespace) { lines.removeLast() }
        if lines.count > savedLines { lines = [cutNotice] + lines.suffix(savedLines) }
        return lines.map { $0 + "\n" }.joined()
    }

    // Names start with the save's milliseconds, so the smallest are the oldest.
    private static func prune(_ folder: URL) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let saved = names.compactMap { name in Int(name.prefix { $0.isNumber }).map { (name, $0) } }
        for (name, _) in saved.sorted(by: { $0.1 < $1.1 }).dropLast(kept) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}
