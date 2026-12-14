import Foundation

public final class TemporaryDefaults: UserDefaults {
    private let directory: URL

    // An absolute suite name makes cfprefsd store the plist in the fixture directory.
    private init?(directory: URL) {
        self.directory = directory
        super.init(suiteName: directory.appendingPathComponent("preferences").path)
    }

    public static func make() throws -> TemporaryDefaults {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent("zenterm-test-defaults-\(UUID().uuidString)")
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        guard let defaults = TemporaryDefaults(directory: directory) else {
            try manager.removeItem(at: directory)
            throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: directory])
        }
        return defaults
    }

    deinit {
        _ = synchronize()
        try? FileManager.default.removeItem(at: directory)
    }
}
