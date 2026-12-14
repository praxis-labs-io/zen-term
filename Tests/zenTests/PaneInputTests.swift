import ArgumentParser
import Foundation
import ServerKit
import Testing
import ZenTermTestSupport

@testable import zen

@Suite(.leakChecked)
struct PaneInputTests {
    private static let multiline = #"""
        Review "$HOME" and 'two words'.
        Keep `literal` and café.

        """# + "\n"

    @Test func taskFileUsesTheCallersFolderAndPreservesEveryByte() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let bytes = Data(Self.multiline.utf8)
        try bytes.write(to: folder.appendingPathComponent("first task.txt"))

        let run = try #require(
            try Zen.parseAsRoot([
                "pane", "run", "--task-file", "first task.txt", "--machine", "air", "--cwd", "/remote", "pi",
            ]) as? PaneCommands.Run)
        let task = try #require(try run.options(in: folder.path).task)

        #expect(Data(task.utf8) == bytes)
    }

    @Test func taskAndTaskFileAreMutuallyExclusive() throws {
        let error = try #require(throws: (any Error).self) {
            try Zen.parseAsRoot(["pane", "run", "--task", "Review", "--task-file", "task.txt", "pi"])
        }
        #expect(Zen.message(for: error) == "Pass --task or --task-file, not both.")
    }

    @Test func missingOrUnreadableTaskFileNamesTheFlagAndPath() throws {
        let folder = FileManager.default.temporaryDirectory
        for path in [UUID().uuidString, "."] {
            let run = try #require(
                try Zen.parseAsRoot(["pane", "run", "--task-file", path, "pi"]) as? PaneCommands.Run)
            let expectedPath = CommandPath.absolute(path, in: folder.path)
            let error = try #require(throws: ValidationError.self) {
                try run.options(in: folder.path)
            }
            #expect(error.message.contains("Could not read --task-file at \(expectedPath)"))
        }
    }

    @Test func dashReadsStdinEvenWhenItIsATerminal() throws {
        let send = try #require(try Zen.parseAsRoot(["pane", "send", "31", "-"]) as? PaneCommands.Send)
        let bytes = Data(Self.multiline.utf8)
        var chunks = [bytes].makeIterator()
        let message = try send.message(stdinIsTerminal: true) { _ in chunks.next() }

        #expect(send.pane == 31)
        #expect(Data(message.utf8) == bytes)
    }

    @Test func missingTextReadsPipedStdin() throws {
        let send = try #require(try Zen.parseAsRoot(["pane", "send", "--pane", "31"]) as? PaneCommands.Send)
        let bytes = Data(Self.multiline.utf8)
        let split = try #require(bytes.firstIndex(of: 0xC3)) + 1
        var chunks = [Data(bytes.prefix(split)), Data(bytes.dropFirst(split))].makeIterator()
        let message = try send.message(stdinIsTerminal: false) { _ in chunks.next() }

        #expect(send.pane == 31)
        #expect(Data(message.utf8) == bytes)
    }

    @Test func missingTextAtATerminalIsAUsageError() throws {
        let send = try #require(try Zen.parseAsRoot(["pane", "send"]) as? PaneCommands.Send)
        let error = try #require(throws: ValidationError.self) {
            try send.message(stdinIsTerminal: true) { _ in
                Issue.record("Read from a terminal without an explicit dash.")
                return nil
            }
        }
        #expect(error.message == "pane send needs text. Pass - to read standard input.")
    }

    @Test(arguments: [[], ["-"]])
    func emptyStdinRefusesToSubmit(_ textArguments: [String]) throws {
        let send = try #require(
            try Zen.parseAsRoot(["pane", "send", "--enter"] + textArguments) as? PaneCommands.Send)
        let error = try #require(throws: ValidationError.self) {
            try send.message(stdinIsTerminal: false) { _ in nil }
        }
        #expect(error.message == "Standard input contains no text.")
    }

    @Test func stdinStopsReadingAtTheRequestLimit() throws {
        let send = try #require(try Zen.parseAsRoot(["pane", "send", "-"]) as? PaneCommands.Send)
        let limit = ServerFrame.maxPayload
        var bytesRead = 0
        let error = try #require(throws: ValidationError.self) {
            try send.message(stdinIsTerminal: false) { count in
                guard bytesRead <= limit else {
                    Issue.record("Read past the byte that exceeds the request limit.")
                    return nil
                }
                bytesRead += count
                return Data(repeating: 0x61, count: count)
            }
        }
        #expect(bytesRead == limit + 1)
        #expect(error.message.contains("standard input exceeds the server request limit"))
    }

    @Test func taskFileOverTheRequestLimitIsAUsageError() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let writer = try FileHandle(forWritingTo: file)
        defer { try? writer.close() }
        try writer.truncate(atOffset: UInt64(ServerFrame.maxPayload + 1))

        let run = try #require(
            try Zen.parseAsRoot(["pane", "run", "--task-file", file.path, "pi"]) as? PaneCommands.Run)
        let error = try #require(throws: ValidationError.self) {
            try run.options(in: file.deletingLastPathComponent().path)
        }
        #expect(error.message.contains("exceeds the server request limit"))
    }

    @Test func explicitTextWinsOverPipedStdin() throws {
        for text in [Self.multiline, ""] {
            let send = try #require(try Zen.parseAsRoot(["pane", "send", text]) as? PaneCommands.Send)
            let message = try send.message(stdinIsTerminal: false) { _ in
                Issue.record("Read stdin instead of using the positional text.")
                return nil
            }

            #expect(send.pane == nil)
            #expect(Data(message.utf8) == Data(text.utf8))
        }
    }
}
