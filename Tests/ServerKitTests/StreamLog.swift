import Foundation

@testable import ServerKit

final class StreamLog: @unchecked Sendable {
    private let lock = NSLock()
    private var output = Data()
    private var all: [ServerAttachment.Event] = []

    func record(_ event: ServerAttachment.Event) {
        lock.withLock {
            all.append(event)
            if case .output(let bytes, _) = event { output.append(bytes) }
        }
    }

    var text: String { lock.withLock { String(decoding: output, as: UTF8.self) } }
    var events: [ServerAttachment.Event] { lock.withLock { all } }

    var ending: TerminalEnding? {
        events.lazy.compactMap { if case .ended(let ending) = $0 { ending } else { nil } }.first
    }

    var reattaches: Int {
        events.filter { $0 == .reattached }.count
    }
}
