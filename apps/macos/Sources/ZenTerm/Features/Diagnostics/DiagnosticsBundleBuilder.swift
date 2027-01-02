import Foundation

nonisolated struct DiagnosticsBundleBuilder {
    let report: SystemReport
    let logFiles: [URL]
    var serverState: URL?
    var serverStatus: String?

    private static let serverLogs = ["core.log", "core.log.1", "holder.log", "holder.log.1"]

    // Skips a file that fails to copy: a rotation can remove one mid-export.
    func stage(into directory: URL) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(report.plainText.utf8)
            .write(to: directory.appendingPathComponent("metadata.txt"))
        for log in logFiles {
            try? fileManager.copyItem(at: log, to: directory.appendingPathComponent(log.lastPathComponent))
        }
        let server = directory.appendingPathComponent("zen-server")
        if let serverState, fileManager.fileExists(atPath: serverState.path) {
            stageServer(from: serverState, into: server)
        }
        if let serverStatus {
            try? fileManager.createDirectory(at: server, withIntermediateDirectories: true)
            try? Data(serverStatus.utf8).write(to: server.appendingPathComponent("status.txt"))
        }
    }

    private func stageServer(from state: URL, into folder: URL) {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in Self.serverLogs {
            try? fileManager.copyItem(at: state.appendingPathComponent(name), to: folder.appendingPathComponent(name))
        }
        guard let data = try? Data(contentsOf: state.appendingPathComponent("terminals.json")),
            let redacted = Self.redactedRegistry(data)
        else { return }
        try? redacted.write(to: folder.appendingPathComponent("terminals.json"))
    }

    // Only what traces a terminal's life leaves the machine: a field a later server adds stays home until listed here.
    private static let tracedFields: Set<String> = [
        "address", "labels", "state", "reason", "exit_code", "signal", "pid", "holder", "keep", "identity", "cols",
        "rows", "created_ms", "program_started_ms", "finished_ms", "restart_after_ms",
    ]

    private static func redactedRegistry(_ data: Data) -> Data? {
        guard let registry = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let terminals = registry["terminals"] as? [String: Any]
        else { return nil }
        let traced = terminals.mapValues { value -> Any in
            (value as? [String: Any])?.filter { tracedFields.contains($0.key) } ?? [:]
        }
        return try? JSONSerialization.data(
            withJSONObject: ["terminals": traced], options: [.prettyPrinted, .sortedKeys])
    }

    func build(to destination: URL) throws {
        let fileManager = FileManager.default
        let parent = fileManager.temporaryDirectory
            .appendingPathComponent("zenterm-diag-\(UUID().uuidString)", isDirectory: true)
        let bundle = parent.appendingPathComponent("ZenTerm Diagnostics", isDirectory: true)
        defer { try? fileManager.removeItem(at: parent) }
        try stage(into: bundle)

        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(
            readingItemAt: bundle, options: .forUploading, error: &coordinationError
        ) { zipped in
            do {
                if fileManager.fileExists(atPath: destination.path) {
                    try fileManager.removeItem(at: destination)
                }
                try fileManager.copyItem(at: zipped, to: destination)
            } catch {
                copyError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let copyError { throw copyError }
    }
}
