import Foundation

// One `hc connect` child: plain-mode hello, then framed mode over its stdin and stdout.
final class ServerLink: @unchecked Sendable {
    static let helloTimeout: TimeInterval = 30

    private let endpoint: ServerEndpoint
    private let process = Process()
    private let toServer = Pipe()
    private let fromServer = Pipe()
    private let stderr = Pipe()
    private let writes = DispatchQueue(label: "zenterm.server.link.writes")
    private let lock = NSLock()
    private var stderrTail = Data()
    private var isClosed = false
    private var timedOut = false
    private var buffer = Data()
    private var consumed = 0

    init(endpoint: ServerEndpoint) {
        self.endpoint = endpoint
    }

    func open(generation: UInt32) throws -> [String: Any] {
        process.executableURL = endpoint.executable
        process.arguments = endpoint.connectArguments
        process.environment = ProcessInfo.processInfo.environment.merging(endpoint.environment) { $1 }
        process.standardInput = toServer
        process.standardOutput = fromServer
        process.standardError = stderr
        stderr.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard let self, !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            lock.withLock { self.stderrTail = (self.stderrTail + chunk).suffix(4096) }
        }
        do {
            try lock.withLock {
                guard !isClosed else { throw ServerError.closed }
                #if canImport(Darwin)
                    _ = fcntl(toServer.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                #endif
                try process.run()
            }
        } catch let error as ServerError {
            throw error
        } catch {
            throw ServerError.launchFailed(detail: error.localizedDescription)
        }
        let deadline = DispatchWorkItem { [weak self] in
            self?.lock.withLock { self?.timedOut = true }
            self?.close()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.helloTimeout, execute: deadline)
        defer { deadline.cancel() }
        var line = try JSONSerialization.data(withJSONObject: Self.hello(generation: generation))
        line.append(0x0A)
        guard (try? toServer.fileHandleForWriting.write(contentsOf: line)) != nil else {
            throw launchFailure()
        }
        guard let reply = readLine() else { throw launchFailure() }
        return try Self.helloResult(reply, generation: generation)
    }

    func readFrames(onFrame: (ServerFrame) -> Void) {
        let reader = fromServer.fileHandleForReading
        while true {
            do {
                while let (frame, end) = try ServerFrame.decode(buffer, at: consumed) {
                    consumed = end
                    onFrame(frame)
                }
            } catch {
                close()
                return
            }
            compact()
            let chunk = reader.availableData
            if chunk.isEmpty { return }
            buffer.append(chunk)
        }
    }

    func send(_ frame: ServerFrame) {
        let handle = toServer.fileHandleForWriting
        let bytes = frame.encoded
        writes.async { [weak self] in
            if (try? handle.write(contentsOf: bytes)) == nil { self?.close() }
        }
    }

    func close() {
        lock.withLock {
            guard !isClosed else { return }
            isClosed = true
            if process.isRunning { process.terminate() }
        }
    }

    private func readLine() -> Data? {
        let reader = fromServer.fileHandleForReading
        while true {
            if let newline = buffer[(buffer.startIndex + consumed)...].firstIndex(of: 0x0A) {
                let line = Data(buffer[(buffer.startIndex + consumed)..<newline])
                consumed = newline + 1 - buffer.startIndex
                return line
            }
            let chunk = reader.availableData
            if chunk.isEmpty { return nil }
            buffer.append(chunk)
        }
    }

    private func compact() {
        guard consumed > 0 else { return }
        buffer = Data(buffer.dropFirst(consumed))
        consumed = 0
    }

    private func launchFailure() -> ServerError {
        if process.isRunning { process.terminate() }
        // swiftlint:disable:next wait_until_exit - the process was just terminated, and open runs on the opens queue
        process.waitUntilExit()
        let (detail, expired) = lock.withLock { (String(decoding: stderrTail, as: UTF8.self), timedOut) }
        if expired { return .launchFailed(detail: "no hello within \(Int(Self.helloTimeout)) seconds") }
        let printed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        return .launchFailed(detail: printed.isEmpty ? "hc connect exited with \(process.terminationStatus)" : printed)
    }

    // Quiet loss keeps the server's line-lost text out of a pane: the pane header says the machine is offline instead.
    static func hello(generation: UInt32) -> [String: Any] {
        [
            "jsonrpc": "2.0", "id": 0, "method": "hello",
            "params": ["framed": true, "generation": generation, "quiet_loss": true],
        ]
    }

    static func helloResult(_ line: Data, generation: UInt32) throws -> [String: Any] {
        guard let reply = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            throw ServerError.malformedReply(String(decoding: line, as: UTF8.self))
        }
        if let error = reply["error"] as? [String: Any] {
            let refusal = ServerConnection.refusal(error)
            guard case .refused("unsupported_generation", _, _) = refusal else { throw refusal }
            let hint = (error["data"] as? [String: Any])?["hint"] as? String ?? ""
            let server = hint.split(separator: " ").last.flatMap { UInt32($0) }
            throw ServerError.unsupportedGeneration(app: generation, server: server)
        }
        guard let result = reply["result"] as? [String: Any] else {
            throw ServerError.malformedReply(String(decoding: line, as: UTF8.self))
        }
        let theirs = (result["generation"] as? NSNumber)?.uint32Value
        guard theirs == generation else {
            throw ServerError.unsupportedGeneration(app: generation, server: theirs)
        }
        guard result["framed"] as? Bool == true else {
            throw ServerError.malformedReply("hello did not switch to framed mode")
        }
        return result
    }
}
