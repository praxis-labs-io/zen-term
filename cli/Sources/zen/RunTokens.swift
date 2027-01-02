import Foundation

// Each `zen pane run` reads the listing before its terminal exists, so two at once would take the same next token. A
// file per server core, held under an exclusive lock, records the last token any of them took.
struct RunTokens {
    private let fd: Int32

    static func file(core: String?, in folder: URL = FileManager.default.temporaryDirectory) -> URL {
        folder.appendingPathComponent("zen-run-tokens-\(core ?? "unknown")")
    }

    // Nil when the file can't be opened or locked.
    static func lock(_ file: URL) -> RunTokens? {
        let fd = open(file.path, O_RDWR | O_CREAT, 0o600)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX) == 0 else {
            close(fd)
            return nil
        }
        return RunTokens(fd: fd)
    }

    // Makes a plan under the core's lock, with a token taker that records each token it takes.
    static func reserving<Plan>(core: String?, _ make: (@escaping (Int) -> Int) throws -> Plan) throws -> Plan {
        let file = file(core: core)
        guard let tokens = lock(file) else { throw unreserved(file) }
        defer { tokens.unlock() }
        var reserved = true
        let plan = try make { next in
            guard let token = tokens.take(atLeast: next) else {
                reserved = false
                return next
            }
            return token
        }
        guard reserved else { throw unreserved(file) }
        return plan
    }

    private static func unreserved(_ file: URL) -> ZenFailure {
        ServerLayout.failure(.failed, "zen could not reserve a pane token in \(file.path).")
    }

    // The larger of `next` and one past the last token taken, recorded as taken. Nil when it can't be recorded.
    func take(atLeast next: Int) -> Int? {
        var buffer = [UInt8](repeating: 0, count: 32)
        let count = pread(fd, &buffer, buffer.count, 0)
        let last = count > 0 ? Int(String(decoding: buffer[..<count], as: UTF8.self)) ?? 0 : 0
        let token = max(next, last + 1)
        let text = Array(String(token).utf8)
        guard ftruncate(fd, 0) == 0, pwrite(fd, text, text.count, 0) == text.count else { return nil }
        return token
    }

    func unlock() {
        flock(fd, LOCK_UN)
        close(fd)
    }
}
