import AppKit
import GhosttyKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

// OSC 7501 is how an agent tells zen it is working or blocked, through ZenTerm's libghostty patch.
@MainActor
@Suite(.serialized, .leakChecked)
final class GhosttyProgramStatusTests: SurfaceHostSuite {
    @Test func supportQueryIsAnswered() async throws {
        let reply = try await runInSurface(
            ["stty raw -echo", "printf '\\033]7501;?\\007'", "dd bs=1 count=8 2>/dev/null > \"$OUT\""],
            until: { $0.count >= 8 })
        #expect(String(decoding: reply, as: UTF8.self) == "\u{1b}]7501;?")
    }

    @Test func eachReportedStateCrossesTheSeam() {
        let cases: [(ghostty_action_program_status_state_e, ghostty_action_program_status_kind_e, Expected)] = [
            (Self.idle, Self.noKind, .idle),
            (Self.working, Self.noKind, .working),
            (Self.done, Self.noKind, .done),
            (Self.blocked, GHOSTTY_PROGRAM_STATUS_KIND_PERMISSION, .blocked(.permission)),
            (Self.blocked, GHOSTTY_PROGRAM_STATUS_KIND_QUESTION, .blocked(.question)),
            (Self.blocked, GHOSTTY_PROGRAM_STATUS_KIND_AUTH, .blocked(.auth)),
            (Self.blocked, Self.noKind, .blocked(nil)),
            (GHOSTTY_PROGRAM_STATUS_STATE_ERROR, Self.noKind, .failed),
        ]
        for (state, kind, expected) in cases {
            #expect(Self.mapped(state, kind)?.state == expected, "\(state) \(kind)")
        }
    }

    private typealias Expected = TerminalProgramStatus.State
    private static let idle = GHOSTTY_PROGRAM_STATUS_STATE_IDLE
    private static let working = GHOSTTY_PROGRAM_STATUS_STATE_WORKING
    private static let done = GHOSTTY_PROGRAM_STATUS_STATE_DONE
    private static let blocked = GHOSTTY_PROGRAM_STATUS_STATE_BLOCKED
    private static let noKind = GHOSTTY_PROGRAM_STATUS_KIND_NONE

    @Test func clearRemovesTheStatus() {
        #expect(Self.mapped(GHOSTTY_PROGRAM_STATUS_STATE_CLEAR, GHOSTTY_PROGRAM_STATUS_KIND_NONE) == nil)
    }

    @Test func appMessageAndTitleCrossTheSeamWithoutControlCharacters() {
        let status = "claude-code".withCString { app in
            "approve\u{1b}[31m Write\u{7}".withCString { msg in
                "Review\u{7} PR".withCString { title in
                    GhosttySurface.programStatus(
                        ghostty_action_program_status_s(
                            state: GHOSTTY_PROGRAM_STATUS_STATE_BLOCKED, kind: GHOSTTY_PROGRAM_STATUS_KIND_PERMISSION,
                            app: app, msg: msg, title: title))
                }
            }
        }
        #expect(status?.app == "claude-code")
        #expect(status?.message == "approve[31m Write")
        #expect(status?.title == "Review PR")
    }

    @Test func aBlockedReportReachesTheDelegate() async throws {
        let spy = StatusSpy()
        let message = Data("approve Write".utf8).base64EncodedString()
        let title = Data("Fix the login bug".utf8).base64EncodedString()
        _ = try await runInSurface(
            [
                "printf '\\033]7501;state=blocked:app=claude-code:kind=permission:msg=\(message):title=\(title)\\007'",
                "sleep 5",
            ], delegate: spy, until: { _ in !spy.statuses.isEmpty })
        #expect(
            spy.statuses.first
                == TerminalProgramStatus(
                    state: .blocked(.permission), app: "claude-code", message: "approve Write",
                    title: "Fix the login bug"))
    }

    @Test func aSubRecordsReportNeverReachesTheDelegate() async throws {
        let spy = StatusSpy()
        _ = try await runInSurface(
            [
                "printf '\\033]7501;state=error:app=claude-code:id=deploy\\007'",
                "printf '\\033]7501;state=working:app=claude-code\\007'",
                "sleep 5",
            ], delegate: spy, until: { _ in !spy.statuses.isEmpty })
        #expect(spy.statuses.map { $0?.state } == [.working])
    }

    private static func mapped(
        _ state: ghostty_action_program_status_state_e, _ kind: ghostty_action_program_status_kind_e
    ) -> TerminalProgramStatus? {
        "".withCString { empty in
            GhosttySurface.programStatus(
                ghostty_action_program_status_s(state: state, kind: kind, app: empty, msg: empty, title: empty))
        }
    }

    private final class StatusSpy: TerminalSurfaceDelegate {
        var statuses: [TerminalProgramStatus?] = []
        func surface(_ s: TerminalSurface, programStatusDidChange status: TerminalProgramStatus?) {
            statuses.append(status)
        }
    }

    private func runInSurface(
        _ lines: [String], delegate: TerminalSurfaceDelegate? = nil, until done: @escaping (Data) -> Bool
    ) async throws -> Data {
        let stem = NSTemporaryDirectory() + "zen7501-\(UUID().uuidString)"
        let output = "\(stem)-out"
        let script = "\(stem).sh"
        defer {
            try? FileManager.default.removeItem(atPath: output)
            try? FileManager.default.removeItem(atPath: script)
        }
        try (["OUT='\(output)'"] + lines).joined(separator: "\n").write(
            toFile: script, atomically: true, encoding: .utf8)

        let surface = mount(GhosttySurface())
        surface.delegate = delegate
        surface.start(TerminalSurfaceConfig(command: "/bin/sh", args: [script]))
        try requireStarted(surface)

        var data = Data()
        await waitUntil("the surface to finish", timeout: .seconds(10)) {
            data = FileManager.default.contents(atPath: output) ?? Data()
            return done(data)
        }
        #expect(done(data), "the surface printed \(String(decoding: data, as: UTF8.self).debugDescription)")
        return data
    }
}
