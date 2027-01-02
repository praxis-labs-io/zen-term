import AppKit
import Darwin
import Foundation
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

// What a pane in a server terminal costs in throughput, echo, attach time, replay size and server memory.
@MainActor
@Suite(
    .leakChecked, .serialized, ServedSurfaceSuite.prerequisites, .testServer,
    .enabled(
        if: ProcessInfo.processInfo.environment["ZENTERM_MEASURE_SERVER_BUDGETS"] == "1",
        "Run bin/measure-server-budgets to measure server budgets"))
final class ServerTerminalBudgetTests: ServedSurfaceSuite {
    private enum MeasureError: Error {
        case footprintUnreadable(pid: pid_t, status: Int32)
    }

    private static let throughputRatio = 2.5
    private static let echoAddedMedian = 0.002
    private static let echoAddedP95 = 0.005
    private static let attachMedian = 0.3
    private static let replayRatio = 1.25
    private static let idleBytesPerTerminal = 4.0 * 1024 * 1024
    private static let fullScrollbackRatio = 1.25

    private static let throughputBytes = 4 << 20
    // The server keeps about 1.2 MB of these lines at its 10 MiB scrollback limit, so this fills it several times over.
    private static let fullScrollbackBytes = 8 << 20
    private static let fixtureLine =
        " the quick brown fox \u{1b}[1;31mjumps\u{1b}[0m over the lazy dog \u{1b}[32m0123456789\u{1b}[0m\n"
    private static let fixtureMarker = Data("the quick brown fox".utf8)
    private static let lastLine = Data("FILLED".utf8)
    private static let lineBytes = 7 + fixtureLine.utf8.count
    private static let keyCodes: [Character: UInt16] = ["a": 0, "s": 1, "d": 2, "f": 3, "j": 38, "k": 40, "l": 37]
    private static let echoColumns = 40
    // Runner load slows one round for a moment, while a slower echo path slows every round.
    private static let echoRounds = 3

    @Test func throughputOfALargeCat() async throws {
        let fixture = try writeFixture(bytes: Self.throughputBytes)
        let server = terminalServer()
        let script =
            "printf 'READY\\n'; n=0; while read go; do cat '\(fixture.path)'; n=$((n+1)); printf 'DONE %s\\n' $n; done"
        let directPane = directSurface(script)
        let servedPane = try await servedSurface(script, on: server)
        let directGrid = try await readyGrid(directPane)
        let servedGrid = try await readyGrid(servedPane)
        var direct: [Double] = []
        var served: [Double] = []
        for round in 1...5 {
            direct.append(try await catTime(directPane, directGrid, round: round))
            served.append(try await catTime(servedPane, servedGrid, round: round))
        }

        let ratio = median(served) / median(direct)
        report("throughput: 4 MiB cat, seconds", direct: direct, served: served)
        report("throughput: served median / direct median", ratio, budget: "<= \(Self.throughputRatio)")
        #expect(ratio <= Self.throughputRatio, "throughput budget")
    }

    @Test func keystrokeEchoLatency() async throws {
        let server = terminalServer()
        let script = "stty raw -echo; printf 'READY\\r\\n'; exec cat"
        let directHost = SurfaceHostSuite()
        let direct = directSurface(script, in: directHost)
        let served = try await servedSurface(script, on: server)
        let directGrid = try await readyGrid(direct)
        let servedGrid = try await readyGrid(served)
        direct.focus()
        served.focus()
        var addedMedians: [Double] = []
        var addedP95s: [Double] = []
        for round in 0..<Self.echoRounds {
            let (directTimes, servedTimes) = try await echoLatencies(
                (direct, directGrid), (served, servedGrid), keys: 120, round: round)
            addedMedians.append(median(servedTimes) - median(directTimes))
            addedP95s.append(percentile(servedTimes, 0.95) - percentile(directTimes, 0.95))
            report("echo: round \(round + 1) keystroke to grid, seconds", direct: directTimes, served: servedTimes)
        }

        report("echo: added median per round, seconds", addedMedians)
        report("echo: added p95 per round, seconds", addedP95s)
        report("echo: added median, median of rounds", median(addedMedians), budget: "<= \(Self.echoAddedMedian)")
        report("echo: added p95, median of rounds", median(addedP95s), budget: "<= \(Self.echoAddedP95)")
        #expect(median(addedMedians) <= Self.echoAddedMedian, "echo median budget")
        #expect(median(addedP95s) <= Self.echoAddedP95, "echo p95 budget")
    }

    @Test func attachTimeAndReplaySize_withAFullScrollback() async throws {
        let fixture = try writeFixture(bytes: Self.fullScrollbackBytes)
        var attach: [Double] = []
        var replayRatios: [Double] = []
        var replaySizes: [Double] = []
        var keptLines: [Double] = []
        for _ in 0..<3 {
            let (address, size) = try await filledTerminal(fixture)
            let replay = try await replayBytes(of: address, size: size)
            replaySizes.append(Double(replay.count))
            replayRatios.append(
                Double(replay.count) / Double(occurrences(of: Self.fixtureMarker, in: replay) * Self.lineBytes))
            keptLines.append(Double(try serverLines(of: address)))

            attach.append(try await attachTime(address))
            _ = try await connection.kill(address, caller: nil, byUser: false)
        }

        report("attach: reattach to last line shown, seconds", attach)
        report("attach: lines the server keeps at 10 MiB", keptLines)
        report("attach: replay bytes", replaySizes)
        report("attach: median, seconds", median(attach), budget: "<= \(Self.attachMedian)")
        report("replay: bytes / the lines' original bytes", replayRatios)
        report("replay: median ratio", median(replayRatios), budget: "<= \(Self.replayRatio)")
        #expect(median(attach) <= Self.attachMedian, "attach time budget")
        #expect(median(replayRatios) <= Self.replayRatio, "replay size budget")
    }

    @Test func serverMemoryPerTerminal_idleAndWithAFullScrollback() async throws {
        let fixture = try writeFixture(bytes: Self.fullScrollbackBytes)
        let pid = try #require(try root.hcJSON(["server", "status"])["pid"] as? Int)
        let count = 10
        let base = try footprint(pid_t(pid))
        for _ in 0..<count {
            _ = try await run(["/bin/sh", "-c", "exec sleep 600"])
        }
        let idled = try footprint(pid_t(pid))
        var filling: [String] = []
        for index in 0..<count {
            let done = root.scratch.appendingPathComponent("filled-\(index)")
            let script = "cat '\(fixture.path)'; printf 'FILLED\\n'; touch '\(done.path)'; exec sleep 600"
            filling.append(try await run(["/bin/sh", "-c", script]).address)
        }
        await waitUntil("every program to write its output", timeout: .seconds(120)) {
            (0..<count).allSatisfy {
                FileManager.default.fileExists(atPath: self.root.scratch.appendingPathComponent("filled-\($0)").path)
            }
        }
        for address in filling {
            await waitUntil("the server to take \(address)'s output", timeout: .seconds(120)) {
                ((try? self.root.hcJSON(["read", address]))?["text"] as? String)?.contains("FILLED") == true
            }
        }
        let filled = try footprint(pid_t(pid))
        let idle = (idled - base) / Double(count)
        let full = (filled - idled) / Double(count)

        let mib = 1024.0 * 1024
        let limit = Double(TerminalServer.scrollbackLimitBytes)
        report("memory: idle MiB per terminal", idle / mib, budget: "<= \(Self.idleBytesPerTerminal / mib)")
        report("memory: full scrollback / scrollback limit", full / limit, budget: "<= \(Self.fullScrollbackRatio)")
        #expect(idle <= Self.idleBytesPerTerminal, "idle memory budget")
        #expect(full <= Self.fullScrollbackRatio * limit, "full scrollback memory budget")
    }

    private func writeFixture(bytes: Int) throws -> URL {
        var data = Data(capacity: bytes + Self.lineBytes)
        var number = 0
        while data.count < bytes {
            data.append(contentsOf: Array(String(format: "%07d", number).utf8))
            data.append(contentsOf: Array(Self.fixtureLine.utf8))
            number += 1
        }
        let url = root.scratch.appendingPathComponent("fixture-\(bytes)")
        try data.write(to: url)
        return url
    }

    private func directSurface(_ script: String, in surfaceHost: SurfaceHostSuite? = nil) -> GhosttySurface {
        let surface = surfaceHost?.mount(GhosttySurface(screen: .alwaysOn)) ?? mountedSurface(delegate: nil)
        surface.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", script], workingDirectory: root.scratch))
        return surface
    }

    private func servedSurface(_ script: String, on server: TerminalServer) async throws -> GhosttySurface {
        let surface = mountedSurface(delegate: nil)
        server.start(
            surface, TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", script], workingDirectory: root.scratch),
            labels: ["owner": tag])
        await waitUntil("the pane to start in a server terminal", timeout: Self.serverTimeout) {
            surface.isStarted && server.address(of: surface) != nil
        }
        return surface
    }

    private func readyGrid(_ surface: GhosttySurface) async throws -> TerminalGrid {
        await waitUntil("the surface to start", timeout: Self.serverTimeout) { surface.grid != nil }
        let grid = try #require(surface.grid, "the surface never started")
        let ready = await awaitLine(grid) { $0 == "READY" }
        _ = try #require(ready, "the program never printed READY: \(screen(grid).suffix(5))")
        return grid
    }

    private func catTime(_ surface: GhosttySurface, _ grid: TerminalGrid, round: Int) async throws -> Double {
        let start = ProcessInfo.processInfo.systemUptime
        surface.submit()
        let end = await uptimeWhen(every: 0.002, timeout: 120) { self.lineAboveCursor(grid) == "DONE \(round)" }
        return try #require(end, "the cat never finished") - start
    }

    private func echoLatencies(
        _ direct: (GhosttySurface, TerminalGrid), _ served: (GhosttySurface, TerminalGrid), keys: Int, round: Int
    ) async throws -> (direct: [Double], served: [Double]) {
        let letters = Array(Self.keyCodes.keys)
        var latencies: ([Double], [Double]) = ([], [])
        for index in 0..<keys {
            let column = index % Self.echoColumns
            let letter = letters[index % letters.count]
            let order = (index + round).isMultiple(of: 2) ? [direct, served] : [served, direct]
            for (surface, grid) in order {
                let window = try #require(surface.view.window)
                if column == 0, grid.cursorPoint?.column != 0 {
                    try press("\r", keyCode: 36, in: window)
                    let returned = await uptimeWhen(every: 0.0002, timeout: 5) { grid.cursorPoint?.column == 0 }
                    _ = try #require(returned, "the carriage return never echoed")
                }
                let start = ProcessInfo.processInfo.systemUptime
                try press(letter, keyCode: Self.keyCodes[letter] ?? 0, in: window)
                let echoed = await uptimeWhen(every: 0.0002, timeout: 5) { grid.cursorPoint?.column == column + 1 }
                let latency = try #require(echoed, "key \(index) never echoed") - start
                if surface === direct.0 { latencies.0.append(latency) } else { latencies.1.append(latency) }
            }
        }
        return latencies
    }

    private func press(_ character: Character, keyCode: UInt16, in window: NSWindow) throws {
        for type: NSEvent.EventType in [.keyDown, .keyUp] {
            let event = try #require(
                NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: String(character),
                    charactersIgnoringModifiers: String(character), isARepeat: false, keyCode: keyCode))
            window.sendEvent(event)
        }
    }

    private func filledTerminal(_ fixture: URL) async throws -> (String, (columns: Int, rows: Int)) {
        let server = terminalServer()
        let script = "cat '\(fixture.path)'; printf 'FILLED\\n'; exec sleep 600"
        let surface = try await servedSurface(script, on: server)
        let grid = try #require(surface.grid)
        await waitUntil("the terminal to finish its output", timeout: .seconds(120)) {
            self.lineAboveCursor(grid) == "FILLED"
        }
        let address = try #require(server.address(of: surface))
        let size = try #require(surface.laidOutGridSize)
        server.detachAll()
        host.dispose(surface)
        return (address, size)
    }

    private func replayBytes(of address: String, size: (columns: Int, rows: Int)) async throws -> Data {
        let received = Received()
        let attachment = try await connection.attach(
            address, columns: size.columns, rows: size.rows, history: TerminalServer.attachHistory, display: nil
        ) { event in
            if case .output(let bytes, _) = event { received.append(bytes) }
        }
        defer { attachment.detach() }
        await waitUntil("the replay to reach the terminal's last line", timeout: .seconds(60)) {
            received.contains(Self.lastLine)
        }
        return received.data
    }

    private func attachTime(_ address: String) async throws -> Double {
        let server = terminalServer()
        _ = try await server.liveTerminals()
        let surface = mountedSurface(delegate: nil)
        defer {
            server.detachAll()
            host.dispose(surface)
        }
        let start = ProcessInfo.processInfo.systemUptime
        server.reattach(
            surface, to: address,
            TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", "exit"], workingDirectory: root.scratch), labels: [:]
        )
        let shown = await uptimeWhen(every: 0.001, timeout: 60) {
            surface.grid.map { self.lineAboveCursor($0) == "FILLED" } == true
        }
        let end = try #require(shown, "the reattached pane never showed the terminal's last line")
        return end - start
    }

    private func serverLines(of address: String) throws -> Int {
        let text = try #require(try root.hcJSON(["read", address, "--lines", "1000000"])["text"] as? String)
        return text.split(separator: "\n", omittingEmptySubsequences: false).count
    }

    private func run(_ argv: [String]) async throws -> ServerTerminal {
        try await connection.run(
            TerminalRunRequest(argv: argv, cwd: root.scratch.path, labels: ["owner": tag], columns: 100, rows: 30))
    }

    private func lineAboveCursor(_ grid: TerminalGrid) -> String? {
        guard let cursor = grid.cursorPoint, cursor.row > 0, let row = grid.row(cursor.row - 1) else { return nil }
        return row.cells.map(\.text).joined().trimmingCharacters(in: .whitespaces)
    }

    // Reads the clock at a step finer than the 2 ms echo budget, freeing the main actor between reads.
    private func uptimeWhen(every interval: TimeInterval, timeout: TimeInterval, _ done: () -> Bool) async -> Double? {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while ProcessInfo.processInfo.systemUptime < deadline {
            if done() { return ProcessInfo.processInfo.systemUptime }
            do { try await Task.sleep(for: .seconds(interval), tolerance: .zero) } catch { break }
        }
        return done() ? ProcessInfo.processInfo.systemUptime : nil
    }

    private func footprint(_ pid: pid_t) throws -> Double {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        guard status == 0 else { throw MeasureError.footprintUnreadable(pid: pid, status: status) }
        return Double(info.ri_phys_footprint)
    }

    private func occurrences(of needle: Data, in haystack: Data) -> Int {
        var count = 0
        var range = haystack.startIndex..<haystack.endIndex
        while let found = haystack.range(of: needle, in: range) {
            count += 1
            range = found.upperBound..<haystack.endIndex
        }
        return max(count, 1)
    }

    private func median(_ values: [Double]) -> Double { percentile(values, 0.5) }

    private func percentile(_ values: [Double], _ fraction: Double) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return .nan }
        return sorted[Int((Double(sorted.count - 1) * fraction).rounded())]
    }

    private func spread(_ values: [Double]) -> String {
        let format = { (value: Double) in String(format: "%.4f", value) }
        return "min \(format(values.min() ?? .nan)) median \(format(median(values))) "
            + "p95 \(format(percentile(values, 0.95))) max \(format(values.max() ?? .nan)) n \(values.count)"
    }

    private func report(_ name: String, direct: [Double], served: [Double]) {
        print("BUDGET \(name) | direct \(spread(direct)) | served \(spread(served))")
    }

    private func report(_ name: String, _ values: [Double]) {
        print("BUDGET \(name) | \(spread(values))")
    }

    private func report(_ name: String, _ value: Double, budget: String) {
        print("BUDGET \(name) | \(String(format: "%.4f", value)) | budget \(budget)")
    }
}

private final class Received: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes = Data()

    func append(_ chunk: Data) { lock.withLock { bytes.append(chunk) } }
    func contains(_ needle: Data) -> Bool { lock.withLock { bytes.range(of: needle) != nil } }
    var count: Int { lock.withLock { bytes.count } }
    var data: Data { lock.withLock { bytes } }
}
