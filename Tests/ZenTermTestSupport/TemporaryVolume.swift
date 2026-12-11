import Foundation

// Whether the temporary folder's volume finds a path spelled in another case, as APFS does by default.
public nonisolated enum TemporaryVolume {
    public static let isCaseInsensitive: Bool = {
        let probe = FileManager.default.temporaryDirectory.appendingPathComponent("zt-case-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: probe, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: probe) }
        return FileManager.default.fileExists(atPath: probe.path.uppercased())
    }()
}
