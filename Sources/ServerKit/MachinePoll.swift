import Foundation

// Lists the added machines on a timer, for a server whose hello lacks `machine_events`.
struct MachinePoll: Sendable {
    // herdr-app polls at this rate, and a machine's state is shown, never acted on, so a few seconds late is fine.
    var interval: TimeInterval = 2.5
    var sleep: @Sendable (TimeInterval) async -> Void = { seconds in
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    static func isNeeded(hello: [String: Any]) -> Bool {
        !((hello["features"] as? [String])?.contains("machine_events") ?? false)
    }

    // `pass` lists once, and returns false once the link it lists on is gone.
    func run(_ pass: @Sendable () async -> Bool) async {
        while await pass() { await sleep(interval) }
    }
}
