import AppLog
import Foundation

// Reads one `events.subscribe` stream down to each terminal's foreground and to when a terminal may have appeared.
final class ForegroundWatch: @unchecked Sendable {
    typealias Change = @Sendable (_ address: String, _ foreground: TerminalForeground?) -> Void

    private let onChange: Change
    private let onAppearance: @Sendable () -> Void
    private let deliveries = DispatchQueue(label: "zenterm.server.foreground")
    private var partialLine = Data()
    private var snapshotSeq: UInt64 = 0
    private var reported: Set<String> = []

    init(onChange: @escaping Change, onAppearance: @escaping @Sendable () -> Void = {}) {
        self.onChange = onChange
        self.onAppearance = onAppearance
    }

    func subscribed(_ reply: Data) {
        let params = (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any] ?? [:]
        deliveries.async { [self] in
            partialLine = Data()
            apply(snapshot: params)
        }
    }

    func receive(_ bytes: Data, then done: @escaping @Sendable () -> Void) {
        deliveries.async { [self] in
            partialLine.append(bytes)
            while let end = partialLine.firstIndex(of: UInt8(ascii: "\n")) {
                let line = partialLine[partialLine.startIndex..<end]
                partialLine = Data(partialLine[partialLine.index(after: end)...])
                apply(line: line)
            }
            done()
        }
    }

    private func apply(line: Data) {
        guard let message = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
            let params = message["params"] as? [String: Any]
        else { return }
        switch message["method"] as? String {
        case "missed": apply(snapshot: params)
        case "event": apply(event: params)
        default: break
        }
    }

    private func apply(snapshot params: [String: Any]) {
        snapshotSeq = (params["seq"] as? NSNumber)?.uint64Value ?? 0
        var listed: Set<String> = []
        for record in params["terminals"] as? [[String: Any]] ?? [] {
            guard let address = record["address"] as? String else { continue }
            listed.insert(address)
            change(address, TerminalForeground(json: record["foreground"]))
        }
        for gone in reported.subtracting(listed) { change(gone, nil) }
        onAppearance()
    }

    private func change(_ address: String, _ foreground: TerminalForeground?) {
        if foreground == nil { reported.remove(address) } else { reported.insert(address) }
        onChange(address, foreground)
    }

    private func apply(event params: [String: Any]) {
        guard let address = params["terminal"] as? String,
            ((params["seq"] as? NSNumber)?.uint64Value ?? .max) > snapshotSeq
        else { return }
        switch params["type"] as? String {
        case "foreground": change(address, TerminalForeground(json: params["data"]))
        case "created":
            change(address, TerminalForeground(json: (params["data"] as? [String: Any])?["foreground"]))
            onAppearance()
        case "labels": onAppearance()
        case "restarted":
            Log.info("server terminal \(address) restarted in place", category: .server)
            change(address, TerminalForeground(json: (params["data"] as? [String: Any])?["foreground"]))
            onAppearance()
        case "lost":
            let reason = (params["data"] as? [String: Any])?["reason"] as? String ?? "unknown"
            Log.info("server terminal \(address) lost its program (\(reason)), kept for a restart", category: .server)
            change(address, nil)
        case "finished", "removed": change(address, nil)
        default: break
        }
    }
}
