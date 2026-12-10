import AppKit
import AppLog
import TerminalKit

// A file link in a pane on another machine opens a read-only copy fetched from that machine, since this Mac's file at
// the same path is another file, and an edit to the copy never goes back.
@MainActor
final class RemoteFileOpener {
    typealias Exec =
        @Sendable (_ argv: [String], _ machine: String, _ timeout: TimeInterval) async throws
        -> MachineExecResult
    typealias Open = @MainActor (URL) -> Void

    nonisolated enum Refusal: Error, Equatable, Sendable {
        case folder, missing, tooLarge, notCopied, unreachable
    }

    // zen-server's `machine.exec` keeps 8 MB of stdout.
    nonisolated static let maxFileBytes = 8 << 20
    nonisolated static let defaultRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("ZenTerm", isDirectory: true).appendingPathComponent("Remote Files", isDirectory: true)
    private nonisolated static let timeout: TimeInterval = 30
    private nonisolated static let folderExit: Int32 = 3
    private nonisolated static let missingExit: Int32 = 4
    private nonisolated static let tooLargeExit: Int32 = 5

    // Prints the file's absolute path to stderr and its bytes to stdout, so a file of exactly the cap still fits.
    nonisolated static let script = """
        p=$1
        case $p in "~") p=$HOME ;; "~/"*) p=$HOME/${p#"~/"} ;; /*) ;; *) p=$PWD/$p ;; esac
        [ -d "$p" ] && exit \(folderExit)
        [ -e "$p" ] || exit \(missingExit)
        [ $(wc -c < "$p") -gt \(maxFileBytes) ] && exit \(tooLargeExit)
        printf '%s' "$p" >&2
        exec cat -- "$p"
        """

    private let exec: Exec
    private let open: Open
    private let root: URL

    init(exec: @escaping Exec, open: @escaping Open, root: URL = RemoteFileOpener.defaultRoot) {
        self.exec = exec
        self.open = open
        self.root = root
    }

    @discardableResult
    func open(_ link: RemoteFileLink, onFailure: @escaping @MainActor (ToastContent) -> Void) -> Task<Void, Never> {
        let exec = exec
        let root = root
        return Task { @MainActor [open] in
            switch await Self.copy(link, exec: exec, into: root) {
            case .success(let copy): open(copy)
            case .failure(let why): onFailure(Self.toast(why, link: link))
            }
        }
    }

    @concurrent
    nonisolated static func copy(_ link: RemoteFileLink, exec: Exec, into root: URL) async -> Result<URL, Refusal> {
        let result: MachineExecResult
        do {
            result = try await exec(["/bin/sh", "-c", script, "sh", link.path], link.machine, timeout)
        } catch {
            Log.warning("\(link.path) was not read from \(link.machine): \(error)", category: .surface)
            return .failure(.unreachable)
        }
        switch result.code {
        case 0? where result.truncated: return .failure(.tooLarge)
        case 0? where !result.timedOut: break
        case folderExit?: return .failure(.folder)
        case missingExit?: return .failure(.missing)
        case tooLargeExit?: return .failure(.tooLarge)
        default:
            Log.warning(
                "\(link.path) was not read from \(link.machine): exit \(String(describing: result.code))",
                category: .surface)
            return .failure(.notCopied)
        }
        let there = String(decoding: result.stderr, as: UTF8.self)
        guard let url = copyURL(for: there, machine: link.machine, in: root) else { return .failure(.notCopied) }
        do {
            try store(result.stdout, at: url, under: root)
            return .success(url)
        } catch {
            Log.warning("a copy of \(there) from \(link.machine) was not saved: \(error)", category: .surface)
            return .failure(.notCopied)
        }
    }

    // A path with `..` in it, or a machine name that climbs, never lands outside the machine's folder under `root`.
    nonisolated static func copyURL(for path: String, machine: String, in root: URL) -> URL? {
        guard path.hasPrefix("/"), !machine.isEmpty, machine != ".", machine != "..", !machine.contains("/")
        else { return nil }
        let folder = root.appendingPathComponent(machine, isDirectory: true).standardized
        let parts = URL(fileURLWithPath: path).standardized.pathComponents.filter { $0 != "/" && $0 != ".." }
        guard !parts.isEmpty else { return nil }
        let url = parts.reduce(folder) { $0.appendingPathComponent($1) }.standardized
        guard url.path.hasPrefix(folder.path + "/") else { return nil }
        return url
    }

    // An earlier copy is read-only, so it goes before the write; an earlier file where a folder must go goes too.
    nonisolated static func store(_ bytes: Data, at url: URL, under root: URL) throws {
        let files = FileManager.default
        var folder = root.standardized
        for part in url.deletingLastPathComponent().standardized.pathComponents.dropFirst(folder.pathComponents.count) {
            folder.appendPathComponent(part, isDirectory: true)
            var isFolder: ObjCBool = false
            if files.fileExists(atPath: folder.path, isDirectory: &isFolder), !isFolder.boolValue {
                try files.removeItem(at: folder)
            }
        }
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? files.removeItem(at: url)
        try bytes.write(to: url)
        try files.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
    }

    static func toast(_ why: Refusal, link: RemoteFileLink) -> ToastContent {
        let name = (link.path as NSString).lastPathComponent
        let machine = link.machine
        return switch why {
        case .folder:
            ToastContent(
                variant: .warning, title: "Folder Not Opened",
                message: "\(name) is a folder on \(machine), so it was not opened.")
        case .missing:
            ToastContent(variant: .warning, title: "File Not Found", message: "\(name) is not on \(machine).")
        case .tooLarge:
            ToastContent(
                variant: .warning, title: "File Not Opened",
                message: "\(name) is over \(maxFileBytes >> 20) MB, so it was not copied from \(machine).")
        case .notCopied:
            ToastContent(
                variant: .warning, title: "File Not Opened", message: "\(name) could not be copied from \(machine).")
        case .unreachable:
            ToastContent(
                variant: .warning, title: "File Not Opened",
                message: "\(machine) could not be reached, so \(name) was not opened.")
        }
    }
}
