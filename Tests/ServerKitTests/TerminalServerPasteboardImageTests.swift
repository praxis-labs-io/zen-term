import AppKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

@MainActor
@Suite(.leakChecked, .serialized, ServerSuite.serverBuilt, .testServer)
final class TerminalServerPasteboardImageTests: ServerSuite {
    private lazy var server = root.terminalServer()

    @Test func execHandsItsInputToTheProgramAsStdin() async throws {
        let input = Data((0..<256).map { UInt8($0) })

        let result = try await connection.exec(["/bin/cat"], in: "/tmp", on: nil, input: input, timeout: 30)

        #expect(result.code == 0)
        #expect(result.stdout == input)
    }

    @Test func theScriptPutsTheImageOnThePasteboard() async throws {
        let name = NSPasteboard.Name("com.zenterm.tests.\(UUID().uuidString)")
        let pasteboard = NSPasteboard(name: name)
        defer { pasteboard.releaseGlobally() }
        let png = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            )?.representation(using: .png, properties: [:]))

        try await server.setPasteboardImage(png, on: nil, pasteboardNamed: name.rawValue, timeout: 30)

        #expect(pasteboard.data(forType: .png) == png)
    }

    @Test func aPutFileLandsBesideItsTerminal_withItsName() async throws {
        let terminal = try await connection.run(
            TerminalRunRequest(argv: ["/bin/sh", "-c", "sleep 60"], cwd: "/tmp", columns: 80, rows: 24))
        let bytes = Data("zen-put".utf8)

        let path = try await server.put(bytes, named: "CleanShot 2026-12-10.png", beside: terminal.address)

        #expect(URL(fileURLWithPath: path).lastPathComponent == "CleanShot_2026-12-10.png", "names land in ASCII")
        #expect(FileManager.default.contents(atPath: path) == bytes)
        _ = try await connection.kill(terminal.address)
    }

    @Test func aProgramTheMachineLacksIsRefusedAsASpawnFailure() async throws {
        do {
            _ = try await server.exec(["zen-no-such-program"], in: nil, on: nil, timeout: 30)
            Issue.record("the exec ran")
        } catch ServerError.refused(let kind, _, _) {
            #expect(kind == TerminalServer.spawnFailed)
        }
    }

    @Test func anImageOverTheExecLimitIsRefusedBeforeItIsSent() async throws {
        let png = Data(count: TerminalServer.maxPasteboardImageBytes + 1)

        await #expect(throws: TerminalServer.PasteboardImageFailure.tooLarge) {
            try await self.server.setPasteboardImage(png, on: "air", timeout: 30)
        }
    }
}
