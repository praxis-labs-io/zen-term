import AppLog
import Foundation
import os

// Reads one `events.subscribe` stream down to each terminal's foreground, program status and appearance.
final class TerminalWatch: Sendable {
    private struct Stream {
        var partialLine = Data()
        var snapshotSeq: UInt64 = 0
        var foregrounds: Set<String> = []
        var statuses: [String: ServerProgramStatus] = [:]
    }

    private enum Delivery {
        case foreground(String, TerminalForeground?)
        case status(String, ServerProgramStatus?)
        case appearance
        case log(String)
    }

    private let handlers: ServerConnection.TerminalWatchHandlers
    private let deliveries = DispatchQueue(label: "zenterm.server.terminals")
    private let stream = OSAllocatedUnfairLock(initialState: Stream())

    init(_ handlers: ServerConnection.TerminalWatchHandlers) {
        self.handlers = handlers
    }

    func subscribed(_ reply: Data) {
        let params = (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any] ?? [:]
        let snapshot = Snapshot(params)
        deliveries.async { [self] in
            deliver(
                stream.withLock { stream in
                    stream.partialLine = Data()
                    return Self.apply(snapshot, to: &stream)
                })
        }
    }

    func receive(_ bytes: Data, then done: @escaping @Sendable () -> Void) {
        deliveries.async { [self] in
            deliver(
                stream.withLock { stream in
                    stream.partialLine.append(bytes)
                    var out: [Delivery] = []
                    while let end = stream.partialLine.firstIndex(of: UInt8(ascii: "\n")) {
                        let line = stream.partialLine[stream.partialLine.startIndex..<end]
                        stream.partialLine = Data(stream.partialLine[stream.partialLine.index(after: end)...])
                        out += Self.apply(line: line, to: &stream)
                    }
                    return out
                })
            done()
        }
    }

    private func deliver(_ out: [Delivery]) {
        for delivery in out {
            switch delivery {
            case .foreground(let address, let foreground): handlers.onForeground(address, foreground)
            case .status(let address, let status): handlers.onStatus(address, status)
            case .appearance: handlers.onAppearance()
            case .log(let line): Log.info(line, category: .server)
            }
        }
    }

    // A parsed subscribe reply or `missed` replay, Sendable so it crosses onto the delivery queue.
    private struct Snapshot: Sendable {
        struct Record: Sendable {
            let address: String
            let foreground: TerminalForeground?
            let status: ServerProgramStatus?
        }

        let seq: UInt64
        let records: [Record]

        init(_ params: [String: Any]) {
            seq = (params["seq"] as? NSNumber)?.uint64Value ?? 0
            records = (params["terminals"] as? [[String: Any]] ?? []).compactMap { record in
                guard let address = record["address"] as? String else { return nil }
                return Record(
                    address: address, foreground: TerminalForeground(json: record["foreground"]),
                    status: Self.status(of: record))
            }
        }

        // A finished terminal stays listed until the server drops it, but its program has no status left.
        static func status(of record: [String: Any]?) -> ServerProgramStatus? {
            guard let record, record["state"] as? String == "live" else { return nil }
            return ServerProgramStatus(
                report: ServerProgramStatus.Report(json: record["status"]),
                turn: (record["turn"] as? NSNumber)?.uint64Value ?? 0)
        }
    }

    private static func apply(line: Data, to stream: inout Stream) -> [Delivery] {
        guard let message = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
            let params = message["params"] as? [String: Any]
        else { return [] }
        switch message["method"] as? String {
        case "missed": return apply(Snapshot(params), to: &stream)
        case "event": return apply(event: params, to: &stream)
        default: return []
        }
    }

    private static func apply(_ snapshot: Snapshot, to stream: inout Stream) -> [Delivery] {
        stream.snapshotSeq = snapshot.seq
        var out: [Delivery] = []
        for record in snapshot.records {
            out += change(record.address, record.foreground, in: &stream)
            out += change(record.address, record.status, in: &stream)
        }
        let listed = Set(snapshot.records.map(\.address))
        for gone in stream.foregrounds.subtracting(listed) {
            out += change(gone, nil as TerminalForeground?, in: &stream)
        }
        for gone in Set(stream.statuses.keys).subtracting(listed) {
            out += change(gone, nil as ServerProgramStatus?, in: &stream)
        }
        return out + [.appearance]
    }

    private static func change(
        _ address: String, _ foreground: TerminalForeground?, in stream: inout Stream
    ) -> [Delivery] {
        if foreground == nil { stream.foregrounds.remove(address) } else { stream.foregrounds.insert(address) }
        return [.foreground(address, foreground)]
    }

    // A terminal whose program never reported and never finished a turn has no status worth delivering.
    private static func change(
        _ address: String, _ status: ServerProgramStatus?, in stream: inout Stream
    ) -> [Delivery] {
        let kept = status.flatMap { $0.report == nil && $0.turn == 0 ? nil : $0 }
        guard stream.statuses[address] != kept else { return [] }
        stream.statuses[address] = kept
        return [.status(address, kept)]
    }

    private static func apply(event params: [String: Any], to stream: inout Stream) -> [Delivery] {
        guard let address = params["terminal"] as? String,
            ((params["seq"] as? NSNumber)?.uint64Value ?? .max) > stream.snapshotSeq
        else { return [] }
        let data = params["data"] as? [String: Any]
        let turn = stream.statuses[address]?.turn ?? 0
        switch params["type"] as? String {
        case "foreground": return change(address, TerminalForeground(json: params["data"]), in: &stream)
        case "status":
            let report = ServerProgramStatus.Report(json: data?["status"])
            return change(address, ServerProgramStatus(report: report, turn: turn), in: &stream)
        case "turn":
            let ended = (data?["turn"] as? NSNumber)?.uint64Value ?? turn
            let report = stream.statuses[address]?.report
            return change(address, ServerProgramStatus(report: report, turn: ended), in: &stream)
        case "created":
            return change(address, TerminalForeground(json: data?["foreground"]), in: &stream)
                + change(address, Snapshot.status(of: data), in: &stream) + [.appearance]
        case "labels": return [.appearance]
        case "restarted":
            return [.log("server terminal \(address) restarted in place")]
                + change(address, TerminalForeground(json: data?["foreground"]), in: &stream)
                + change(address, Snapshot.status(of: data), in: &stream) + [.appearance]
        case "lost":
            let reason = data?["reason"] as? String ?? "unknown"
            return [.log("server terminal \(address) lost its program (\(reason)), kept for a restart")]
                + change(address, nil as TerminalForeground?, in: &stream)
                + change(address, nil as ServerProgramStatus?, in: &stream)
        case "finished", "removed":
            return change(address, nil as TerminalForeground?, in: &stream)
                + change(address, nil as ServerProgramStatus?, in: &stream)
        default: return []
        }
    }
}
