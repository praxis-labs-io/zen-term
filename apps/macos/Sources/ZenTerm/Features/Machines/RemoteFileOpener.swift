import AppKit
import AppLog
import TerminalKit

// A file link in a pane on another machine opens a read-only copy fetched from that machine, since this Mac's file at
// the same path is another file, and an edit to the copy never goes back. Each open gets its own folder, so two files
// whose names differ only in case on that machine, or two clicks at once, never share a copy.
@MainActor
final class RemoteFileOpener {
    typealias Exec =
        @Sendable (_ argv: [String], _ machine: String, _ timeout: TimeInterval) async throws
        -> MachineExecResult
    typealias Open = @MainActor (URL) -> Bool

    nonisolated enum Refusal: Error, Equatable, Sendable {
        case folder, missing, notAFile, tooLarge, notCopied, unreachable, noApp
    }

    // zen-server's `machine.exec` keeps 8 MB of stdout.
    nonisolated static let maxFileBytes = 8 << 20
    nonisolated static let defaultRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("ZenTerm", isDirectory: true).appendingPathComponent("Remote Files", isDirectory: true)
    private nonisolated static let timeout: TimeInterval = 30
    private nonisolated static let resolveTimeout: TimeInterval = 10
    private nonisolated static let folderExit: Int32 = 3
    private nonisolated static let missingExit: Int32 = 4
    private nonisolated static let tooLargeExit: Int32 = 5
    private nonisolated static let notAFileExit: Int32 = 6

    // Leaves `p` the absolute path of the first argument that exists, and ends unless it is a regular file.
    private nonisolated static let find = """
        for p in "$@"; do
          case $p in "~") p=$HOME ;; "~/"*) p=$HOME/${p#"~/"} ;; /*) ;; *) p=$PWD/$p ;; esac
          [ -e "$p" ] && break
        done
        [ -d "$p" ] && exit \(folderExit)
        [ -e "$p" ] || exit \(missingExit)
        [ -f "$p" ] || exit \(notAFileExit)

        """

    // Prints the file's absolute path to stderr and its bytes to stdout, so a file of exactly the cap still fits.
    nonisolated static let script =
        find + """
            [ $(wc -c < "$p") -gt \(maxFileBytes) ] && exit \(tooLargeExit)
            printf '%s' "$p" >&2
            exec cat -- "$p"
            """

    // macOS, GNU and BusyBox all ship `readlink -f`. A newline of its own would hide one that ends the file's name.
    nonisolated static let resolveScript = find + #"exec readlink -fn "$p""#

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
            case .success(let copy): if !open(copy) { onFailure(Self.toast(.noApp, link: link)) }
            case .failure(let why): onFailure(Self.toast(why, link: link))
            }
        }
    }

    @concurrent
    nonisolated static func copy(_ link: RemoteFileLink, exec: Exec, into root: URL) async -> Result<URL, Refusal> {
        let result: MachineExecResult
        switch await run(script, on: link, exec: exec, timeout: timeout) {
        case .success(let ran): result = ran
        case .failure(let why): return .failure(why)
        }
        let there = String(decoding: result.stderr, as: UTF8.self)
        guard let url = copyURL(for: there, machine: link.machine, in: root) else { return .failure(.notCopied) }
        do {
            try store(result.stdout, at: url)
            return .success(url)
        } catch {
            Log.warning("a copy of \(there) from \(link.machine) was not saved: \(error)", category: .surface)
            return .failure(.notCopied)
        }
    }

    // The absolute path of the regular file `link` leads to on its machine, past every symlink.
    nonisolated func resolve(_ link: RemoteFileLink) async -> Result<String, Refusal> {
        await Self.run(Self.resolveScript, on: link, exec: exec, timeout: Self.resolveTimeout).flatMap { result in
            guard let path = String(data: result.stdout, encoding: .utf8), path.hasPrefix("/") else {
                return .failure(.notCopied)
            }
            return .success(path)
        }
    }

    private nonisolated static func run(
        _ script: String, on link: RemoteFileLink, exec: Exec, timeout: TimeInterval
    ) async -> Result<MachineExecResult, Refusal> {
        let result: MachineExecResult
        do {
            let argv = ["/bin/sh", "-c", script, "sh"] + LinkedFile.paths(namedBy: link.path)
            result = try await exec(argv, link.machine, timeout)
        } catch {
            Log.warning("\(link.path) was not read from \(link.machine): \(error)", category: .surface)
            return .failure(.unreachable)
        }
        switch result.code {
        case 0? where result.truncated: return .failure(.tooLarge)
        case 0? where !result.timedOut: return .success(result)
        case folderExit?: return .failure(.folder)
        case missingExit?: return .failure(.missing)
        case tooLargeExit?: return .failure(.tooLarge)
        case notAFileExit?: return .failure(.notAFile)
        default:
            Log.warning(
                "\(link.path) was not read from \(link.machine): exit \(String(describing: result.code))",
                category: .surface)
            return .failure(.notCopied)
        }
    }

    // Only the file's name is kept, so nothing in the path can climb out of the open's own folder under `root`.
    nonisolated static func copyURL(for path: String, machine: String, in root: URL) -> URL? {
        let name = (path as NSString).lastPathComponent
        guard ![machine, name].contains(where: { $0.isEmpty || $0 == "." || $0 == ".." || $0.contains("/") })
        else { return nil }
        return root.appendingPathComponent(machine, isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true).appendingPathComponent(name)
    }

    // Quarantined like a download, so Gatekeeper checks a launchable file another machine sent before it runs.
    nonisolated static func store(_ bytes: Data, at url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url, options: .withoutOverwriting)
        var copy = url
        var values = URLResourceValues()
        values.quarantineProperties = [
            kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload,
            kLSQuarantineAgentNameKey as String: "ZenTerm",
        ]
        try copy.setResourceValues(values)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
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
        case .notAFile:
            ToastContent(
                variant: .warning, title: "File Not Opened",
                message: "\(name) on \(machine) is not a regular file, so it was not opened.")
        case .tooLarge:
            ToastContent(
                variant: .warning, title: "File Not Opened",
                message: "\(name) is over \(maxFileBytes >> 20) MB, so it was not copied from \(machine).")
        case .notCopied:
            ToastContent(
                variant: .warning, title: "File Not Opened", message: "\(name) could not be copied from \(machine).")
        case .noApp:
            ToastContent(
                variant: .warning, title: "File Not Opened", message: "No app on this Mac opens \(name).")
        case .unreachable:
            ToastContent(
                variant: .warning, title: "File Not Opened",
                message: "\(machine) could not be reached, so \(name) was not opened.")
        }
    }
}
