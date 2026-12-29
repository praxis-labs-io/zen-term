import Foundation
import GhosttyKit
import Testing
import ZenTermTestSupport
import os

@testable import TerminalKit

@MainActor
@Suite(.serialized, .leakChecked)
final class GhosttyKittyUploadTests: SurfaceHostSuite {
    private static let statusReport = "\u{1b}[0n"
    private let answers = AnswerRecorder()

    @Test func anUnfinishedImagePastTheLimitIsRefusedAtOnceAndTheNextImageLoads() async throws {
        let io = try await startSurface(imageLimit: 8)
        for chunks in [["AAAA", "AAAA", "AAAA"], ["AAAAAAAAAAAA"]] {
            let refusal = await upload(chunks, keys: "a=T,i=7,f=24,s=1,v=3", to: io)
            #expect(refusal == Self.graphics("i=7;ENOMEM: out of memory"), "\(chunks)")
            let rest = await answer(to: Self.graphics("m=1;AAAA") + Self.graphics("m=0;AAAA"), from: io)
            #expect(rest == "", "the rest of the refused upload")

            let started = await answer(to: Self.graphics("a=T,i=8,f=24,s=1,v=2,m=1;/wAA"), from: io)
            #expect(started == "")
            let finished = await answer(to: Self.graphics("m=0;AAD/"), from: io)
            #expect(finished == Self.graphics("i=8;OK"))
        }
    }

    @Test func anUnfinishedFramePastTheLimitIsRefusedAtOnceAndTheNextFrameLoads() async throws {
        let io = try await startSurface(imageLimit: 11)
        for chunks in [["AAAA", "AAAA", "AAAA", "AAAA"], ["AAAAAAAAAAAAAAAA"]] {
            let image = await answer(to: Self.graphics("a=T,i=7,f=24,s=1,v=1;/wAA"), from: io)
            #expect(image == Self.graphics("i=7;OK"))
            let refusal = await upload(chunks, keys: "a=f,i=7,f=24,s=1,v=1", continuing: "a=f,", to: io)
            #expect(refusal == Self.graphics("i=7;ENOMEM: out of memory"), "\(chunks)")
            _ = await answer(to: Self.graphics("a=f,m=1;AAAA") + Self.graphics("a=f,m=0;AAAA"), from: io)

            let started = await answer(to: Self.graphics("a=f,i=7,f=24,s=1,v=1,m=1;AAD/"), from: io)
            #expect(started == "")
            let finished = await answer(to: Self.graphics("a=f,m=0;"), from: io)
            #expect(finished == Self.graphics("i=7,r=2;OK"), "the refused frame counted as one")
        }
    }

    private func startSurface(imageLimit: Int) async throws -> GhosttyExternalIO {
        let surface = mount(GhosttySurface())
        let io = surface.startExternal(TerminalSurfaceConfig(), host: answers)
        try requireStarted(surface)
        let surfacePtr = try #require(surface.surfacePtr)

        let path = NSTemporaryDirectory() + "zenterm-image-limit-\(UUID().uuidString)"
        try "image-storage-limit = \(imageLimit)\n".write(toFile: path, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(atPath: path) }
        let config = try #require(ghostty_config_new())
        defer { ghostty_config_free(config) }
        ghostty_config_load_file(config, path)
        ghostty_config_finalize(config)
        ghostty_surface_update_config(surfacePtr, config)

        let rows = imageLimit / 3 + 1
        let tooBig = Self.graphics("a=t,i=1,f=24,s=1,v=\(rows);" + String(repeating: "AAAA", count: rows))
        await waitUntil("a whole image past the limit to be refused", timeout: .seconds(5)) {
            await self.answer(to: tooBig, from: io) == Self.graphics("i=1;ENOMEM: out of memory")
        }
        return io
    }

    private func upload(
        _ chunks: [String], keys: String, continuing: String = "", to io: GhosttyExternalIO
    ) async -> String {
        var keys = keys + ","
        for chunk in chunks.dropLast() {
            let within = await answer(to: Self.graphics("\(keys)m=1;\(chunk)"), from: io)
            #expect(within == "", "a chunk within the limit was answered")
            keys = continuing
        }
        return await answer(to: Self.graphics("\(keys)m=1;\(chunks.last ?? "")"), from: io)
    }

    private func answer(to output: String, from io: GhosttyExternalIO) async -> String {
        io.feed(Data((output + "\u{1b}[5n").utf8))
        await waitUntil("the status report after \(output.debugDescription)", timeout: .seconds(5)) {
            self.answers.text.hasSuffix(Self.statusReport)
        }
        return String(answers.take().dropLast(Self.statusReport.count))
    }

    private static func graphics(_ command: String) -> String { "\u{1b}_G\(command)\u{1b}\\" }

    private final class AnswerRecorder: ExternalTerminalIO, Sendable {
        private let state = OSAllocatedUnfairLock(initialState: "")

        var text: String { state.withLock { $0 } }

        func take() -> String {
            state.withLock { text in
                defer { text = "" }
                return text
            }
        }

        func surfaceWrote(_ bytes: Data) {}
        func surfaceAnswered(_ bytes: Data) {
            let answer = String(decoding: bytes, as: UTF8.self)
            state.withLock { $0 += answer }
        }
        func surfaceResized(columns: Int, rows: Int, cellWidth: Int, cellHeight: Int) {}
        func surfaceFocused(_ focused: Bool) {}
        func surfaceThemed(_ theme: TerminalTheme) {}
        func surfaceTerminated(by closer: TerminalCloser) {}
    }
}
