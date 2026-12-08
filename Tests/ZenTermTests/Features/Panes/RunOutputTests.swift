import Foundation
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class RunOutputTests {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("zt-run-output-\(UUID().uuidString)", isDirectory: true)

    init() {
        RunOutput.folderOverrideForTesting = folder
    }

    isolated deinit {
        RunOutput.folderOverrideForTesting = nil
        try? FileManager.default.removeItem(at: folder)
    }

    private func started() -> RecordingSurface {
        let surface = RecordingSurface()
        surface.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", "true"]))
        return surface
    }

    private func save(_ surface: RecordingSurface, token: Int = 7) async throws -> URL {
        let saved = await withCheckedContinuation { done in
            RunOutput.save(surface, token: token) { done.resume(returning: $0) }
        }
        return try #require(saved, "the output was not saved")
    }

    @Test func aPanesOutputIsSavedWhole_readableOnlyByItsOwner() async throws {
        let surface = started()
        surface.scrollback = ["FAIL test_theFirstOne"] + (1...60).map { "line \($0)" }

        let file = try await save(surface)

        #expect(file.path.hasPrefix(folder.path))
        let saved = try String(contentsOf: file, encoding: .utf8)
        #expect(saved.hasPrefix("FAIL test_theFirstOne\nline 1\n"), "\(saved)")
        #expect(saved.contains("line 60\n"), "\(saved)")
        #expect(!saved.contains(RunOutput.cutNotice), "nothing was cut")
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func onlyTheLastScreenLinesAreSaved_underANoticeThatEarlierOutputWasNot() async throws {
        let surface = started()
        surface.rows = Array(repeating: "", count: 24)
        surface.scrollback = (1...2500).map { "line \($0)" }
        let firstKept = surface.scrollback.count + surface.rows.count - RunOutput.savedRows
        surface.recordingGrid.wrappingRows = [firstKept - 1]

        let saved = try String(contentsOf: try await save(surface), encoding: .utf8).components(separatedBy: "\n")

        #expect(saved.first == RunOutput.cutNotice)
        #expect(saved.dropFirst().first == "line \(firstKept + 2)", "a line cut through its wrap is dropped")
        #expect(saved.dropLast().last == "line 2500")
        #expect(saved.count - 2 <= RunOutput.savedRows)
    }

    @Test func onlyTheNewestOutputsAreKept() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for stamp in 1...LaunchedPaneExits.kept {
            try Data("old".utf8).write(to: folder.appendingPathComponent("\(stamp)-1.txt"))
        }

        let kept = try await save(started())

        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(names.count == LaunchedPaneExits.kept)
        #expect(!names.contains("1-1.txt"), "the oldest goes")
        #expect(names.contains(kept.lastPathComponent))
    }
}
