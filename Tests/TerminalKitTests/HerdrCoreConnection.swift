import Foundation

@testable import TerminalKit

// One `hc connect` child speaking herdr-core's framed protocol: JSON-RPC on channel 0, streams on their own.
final class HerdrCoreConnection: @unchecked Sendable {
    enum Kind: UInt8 {
        case data = 0, credit, close, resize, focus, facts, automaticInput
    }

    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let writes = DispatchQueue(label: "hc-writer")
    private let lock = NSLock()
    private var nextID = 1
    private var replies: [Int: (Result<[String: Any], Error>) -> Void] = [:]
    private var streams: [UInt32: (Kind, Data) -> Void] = [:]
    private var early: [UInt32: [(Kind, Data)]] = [:]
    private(set) var hello: [String: Any] = [:]

    struct RPCError: Error { let body: Any }

    init(environment: [String: String]) {
        process.executableURL = URL(fileURLWithPath: NSHomeDirectory() + "/.local/bin/hc")
        process.arguments = ["connect"]
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        process.standardInput = input
        process.standardOutput = output
    }

    func open(_ done: @escaping (Error?) -> Void) {
        Thread.detachNewThread { [self] in
            do {
                try process.run()
                let request =
                    #"{"jsonrpc":"2.0","id":0,"method":"hello","params":{"framed":true,"generation":1}}"# + "\n"
                try input.fileHandleForWriting.write(contentsOf: Data(request.utf8))
                let reader = output.fileHandleForReading
                var line = Data()
                while true {
                    guard let byte = try reader.read(upToCount: 1), !byte.isEmpty else { throw RPCError(body: "eof") }
                    if byte == Data([0x0A]) { break }
                    line.append(byte)
                }
                let reply = try JSONSerialization.jsonObject(with: line) as? [String: Any] ?? [:]
                guard let result = reply["result"] as? [String: Any] else { throw RPCError(body: reply) }
                hello = result
                done(nil)
                readFrames(reader)
            } catch {
                done(error)
            }
        }
    }

    private func readFrames(_ reader: FileHandle) {
        func exactly(_ count: Int) -> Data? {
            var out = Data()
            while out.count < count {
                guard let chunk = try? reader.read(upToCount: count - out.count), !chunk.isEmpty else { return nil }
                out.append(chunk)
            }
            return out
        }
        while let header = exactly(9) {
            let channel = header[0..<4].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            let length = Int(header[5..<9].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
            guard let payload = length == 0 ? Data() : exactly(length) else { return }
            let kind = Kind(rawValue: header[4]) ?? .data
            if channel == 0 {
                guard let message = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
                    let id = message["id"] as? Int
                else { continue }
                lock.lock()
                let reply = replies.removeValue(forKey: id)
                lock.unlock()
                if let result = message["result"] as? [String: Any] {
                    reply?(.success(result))
                } else {
                    reply?(.failure(RPCError(body: message["error"] ?? message)))
                }
                continue
            }
            lock.lock()
            let stream = streams[channel]
            if stream == nil { early[channel, default: []].append((kind, payload)) }
            lock.unlock()
            stream?(kind, payload)
        }
    }

    func send(_ channel: UInt32, _ kind: Kind, _ payload: Data) {
        var frame = Data()
        withUnsafeBytes(of: channel.littleEndian) { frame.append(contentsOf: $0) }
        frame.append(kind.rawValue)
        withUnsafeBytes(of: UInt32(payload.count).littleEndian) { frame.append(contentsOf: $0) }
        frame.append(payload)
        let handle = input.fileHandleForWriting
        writes.async { try? handle.write(contentsOf: frame) }
    }

    func call(_ method: String, _ params: [String: Any], _ done: @escaping (Result<[String: Any], Error>) -> Void) {
        lock.lock()
        let id = nextID
        nextID += 1
        replies[id] = done
        lock.unlock()
        let request: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method, "params": params]
        guard let body = try? JSONSerialization.data(withJSONObject: request) else { return }
        send(0, .data, body)
    }

    func route(_ channel: UInt32, _ handler: @escaping (Kind, Data) -> Void) {
        lock.lock()
        streams[channel] = handler
        let pending = early.removeValue(forKey: channel) ?? []
        lock.unlock()
        for (kind, payload) in pending { handler(kind, payload) }
    }

    func unroute(_ channel: UInt32) {
        lock.lock()
        streams[channel] = nil
        lock.unlock()
    }

    func close() {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
    }
}

// Joins one attach channel to a surface on the external backend.
final class HerdrAttachment: ExternalTerminalIO, @unchecked Sendable {
    let connection: HerdrCoreConnection
    let channel: UInt32
    var feed: GhosttyExternalIO?
    private let lock = NSLock()
    private var written = Data()
    private var sizes: [(columns: Int, rows: Int)] = []
    var closed = false

    init(connection: HerdrCoreConnection, channel: UInt32) {
        self.connection = connection
        self.channel = channel
    }

    func start() {
        connection.route(channel) { [weak self] kind, payload in
            guard let self else { return }
            switch kind {
            case .data:
                self.feed?.feed(payload)
                var credit = UInt32(payload.count).littleEndian
                self.connection.send(self.channel, .credit, Data(bytes: &credit, count: 4))
            case .close: self.closed = true
            default: break
            }
        }
    }

    var writes: Data {
        lock.lock()
        defer { lock.unlock() }
        return written
    }

    var resizes: [(columns: Int, rows: Int)] {
        lock.lock()
        defer { lock.unlock() }
        return sizes
    }

    func surfaceWrote(_ bytes: Data) {
        lock.lock()
        written.append(bytes)
        lock.unlock()
        connection.send(channel, .data, bytes)
    }

    func surfaceResized(columns: Int, rows: Int) {
        lock.lock()
        sizes.append((columns, rows))
        lock.unlock()
        var payload = Data()
        withUnsafeBytes(of: UInt16(columns).littleEndian) { payload.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt16(rows).littleEndian) { payload.append(contentsOf: $0) }
        connection.send(channel, .resize, payload)
    }

    func detach() {
        feed = nil
        connection.unroute(channel)
        connection.send(channel, .close, Data())
    }
}
