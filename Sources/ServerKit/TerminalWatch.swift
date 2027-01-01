import AppLog
import Foundation
import Synchronization

// Reads one `events.subscribe` stream down to each terminal's foreground, program status, labels and appearance, each
// document's version, and the added machines.
final class TerminalWatch: Sendable {
    private struct Stream {
        var partialLine = Data()
        var snapshotSeq: UInt64 = 0
        var foregrounds: Set<String> = []
        var statuses: [String: ServerProgramStatus] = [:]
        var awake: Set<String> = []
        var machines: [ServerMachine] = []
    }

    private enum Delivery {
        case foreground(String, TerminalForeground?)
        case status(String, ServerProgramStatus?)
        case awake(String, Bool)
        case finished(String)
        case labels(String, [String: String])
        case appearance
        case document(ServerDocumentChange)
        case missed
        case machines([ServerMachine])
        case log(String)
    }

    private let handlers: ServerConnection.TerminalWatchHandlers
    private let deliveries = DispatchQueue(label: "zenterm.server.terminals")
    private let stream = Mutex(Stream())

    init(_ handlers: ServerConnection.TerminalWatchHandlers) {
        self.handlers = handlers
    }

    func subscribed(_ reply: Data, at position: UInt64) {
        let params = (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any] ?? [:]
        let snapshot = Snapshot(params)
        deliveries.async { [self] in
            deliver(
                stream.withLock { stream in
                    stream.partialLine = Data()
                    return Self.apply(snapshot, to: &stream) + [.missed]
                }, at: position)
        }
    }

    func receive(_ bytes: Data, at position: UInt64, then done: @escaping @Sendable () -> Void) {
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
                }, at: position)
            done()
        }
    }

    // A `machine.list` reply, for a server that sends no `machine` events.
    func polled(_ reply: Data, at position: UInt64) {
        let params = (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any] ?? [:]
        let machines = ServerMachine.list(params["machines"])
        deliveries.async { [self] in
            deliver(
                stream.withLock { stream in
                    stream.machines = machines
                    return [.machines(machines)]
                }, at: position)
        }
    }

    private func deliver(_ out: [Delivery], at position: UInt64) {
        for delivery in out {
            switch delivery {
            case .foreground(let address, let foreground): handlers.onForeground(address, foreground)
            case .status(let address, let status): handlers.onStatus(address, status)
            case .awake(let address, let held): handlers.onAwake(address, held)
            case .finished(let address): handlers.onFinished(address)
            case .labels(let address, let labels): handlers.onLabels(address, labels)
            case .appearance: handlers.onAppearance()
            case .document(let change): handlers.onDocument(change)
            case .missed: handlers.onMissed()
            case .machines(let machines): handlers.onMachines(machines, position)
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
            let awake: Bool
            let labels: [String: String]?
        }

        let seq: UInt64
        let records: [Record]
        // Nil from a server that lists no machines in its snapshot.
        let machines: [ServerMachine]?

        init(_ params: [String: Any]) {
            seq = (params["seq"] as? NSNumber)?.uint64Value ?? 0
            records = (params["terminals"] as? [[String: Any]] ?? []).compactMap { record in
                guard let address = record["address"] as? String else { return nil }
                return Record(
                    address: address, foreground: TerminalForeground(json: record["foreground"]),
                    status: Self.status(of: record), awake: Self.awake(of: record), labels: Self.labels(of: record))
            }
            machines = params["machines"].map(ServerMachine.list)
        }

        static func awake(of record: [String: Any]?) -> Bool {
            guard let record, record["state"] as? String == "live" else { return false }
            return record["awake"] is [String: Any]
        }

        static func labels(of record: [String: Any]?) -> [String: String]? {
            record?["labels"] as? [String: String]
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
        case "missed": return apply(Snapshot(params), to: &stream) + [.missed]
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
            out += change(record.address, held: record.awake, in: &stream)
            out += held(record.labels, by: record.address)
        }
        let listed = Set(snapshot.records.map(\.address))
        for gone in stream.foregrounds.subtracting(listed) {
            out += change(gone, nil as TerminalForeground?, in: &stream)
        }
        for gone in Set(stream.statuses.keys).subtracting(listed) {
            out += change(gone, nil as ServerProgramStatus?, in: &stream)
        }
        for gone in stream.awake.subtracting(listed) {
            out += change(gone, held: false, in: &stream)
        }
        if let machines = snapshot.machines {
            stream.machines = machines
            out.append(.machines(machines))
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

    private static func change(_ address: String, held: Bool, in stream: inout Stream) -> [Delivery] {
        guard stream.awake.contains(address) != held else { return [] }
        if held { stream.awake.insert(address) } else { stream.awake.remove(address) }
        return [.awake(address, held)]
    }

    private static func held(_ labels: [String: String]?, by address: String) -> [Delivery] {
        labels.map { [.labels(address, $0)] } ?? []
    }

    // A removed machine and a renamed one send `removed` for terminals that still run, so only `finished` is an ending.
    private static func apply(event params: [String: Any], to stream: inout Stream) -> [Delivery] {
        guard ((params["seq"] as? NSNumber)?.uint64Value ?? .max) > stream.snapshotSeq else { return [] }
        switch params["type"] as? String {
        case "doc": return ServerDocumentChange(params).map { [.document($0)] } ?? []
        case "machine": return apply(machine: params["data"], to: &stream)
        default: break
        }
        guard let address = params["terminal"] as? String else { return [] }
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
                + change(address, Snapshot.status(of: data), in: &stream)
                + change(address, held: Snapshot.awake(of: data), in: &stream)
                + held(Snapshot.labels(of: data), by: address) + [.appearance]
        case "awake": return change(address, held: data?["awake"] is [String: Any], in: &stream)
        case "labels": return held(Snapshot.labels(of: data), by: address) + [.appearance]
        case "restarted":
            return [.log("server terminal \(address) restarted in place")]
                + change(address, TerminalForeground(json: data?["foreground"]), in: &stream)
                + change(address, Snapshot.status(of: data), in: &stream)
                + change(address, held: Snapshot.awake(of: data), in: &stream)
                + held(Snapshot.labels(of: data), by: address) + [.appearance]
        case "lost":
            let reason = data?["reason"] as? String ?? "unknown"
            return [.log("server terminal \(address) lost its program (\(reason)), kept for a restart")]
                + change(address, nil as TerminalForeground?, in: &stream)
                + change(address, nil as ServerProgramStatus?, in: &stream)
        case let type? where type == "finished" || type == "removed":
            return change(address, nil as TerminalForeground?, in: &stream)
                + change(address, nil as ServerProgramStatus?, in: &stream)
                + change(address, held: false, in: &stream) + (type == "finished" ? [.finished(address)] : [])
        default: return []
        }
    }

    // A rename keeps the machine's id, so the entry is found by id; `removed` drops it.
    private static func apply(machine data: Any?, to stream: inout Stream) -> [Delivery] {
        guard let machine = ServerMachine(json: data) else { return [] }
        let index = stream.machines.firstIndex { $0.id == machine.id }
        switch (machine.state, index) {
        case ("removed", let index?): stream.machines.remove(at: index)
        case ("removed", nil): return []
        case (_, let index?): stream.machines[index] = machine
        case (_, nil): stream.machines.append(machine)
        }
        return [.machines(stream.machines)]
    }
}
