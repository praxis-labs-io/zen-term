import Foundation
import ServerKit
import os

package final class StreamLog: Sendable {
    private struct State {
        var output = Data()
        var events: [ServerAttachment.Event] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    package init() {}

    package func record(_ event: ServerAttachment.Event) {
        state.withLock {
            $0.events.append(event)
            if case .output(let bytes, _) = event { $0.output.append(bytes) }
        }
    }

    package var text: String { state.withLock { String(decoding: $0.output, as: UTF8.self) } }
    package var events: [ServerAttachment.Event] { state.withLock { $0.events } }

    package var ending: TerminalEnding? {
        events.lazy.compactMap { if case .ended(let ending) = $0 { ending } else { nil } }.first
    }

    package var reattaches: Int {
        events.filter { $0 == .reattached }.count
    }
}
