import Foundation

enum ZenProgram {
    // `zen` ships beside the app binary, and `bin/run` builds it beside the dev one.
    static func url(beside executable: URL? = Bundle.main.executableURL) -> URL? {
        guard let program = executable?.deletingLastPathComponent().appendingPathComponent("zen"),
            FileManager.default.isExecutableFile(atPath: program.path)
        else { return nil }
        return program
    }
}
