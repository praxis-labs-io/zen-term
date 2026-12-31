import AppKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .scopedAppConfig)
@MainActor
struct ShortcutRecorderTests {
    private final class Recording {
        let capturer: FakeKeybindCapturer
        private(set) var written: [ShortcutWriter.Edit] = []
        private(set) var events: [String] = []
        private var answers: [ShortcutWriter.Completion] = []
        private let host = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        private let anchor = NSView(frame: NSRect(x: 20, y: 20, width: 80, height: 20))
        private(set) lazy var recorder = ShortcutRecorder(capturer: capturer) { [weak self] edit, _, completion in
            self?.written.append(edit)
            self?.answers.append(completion)
        }

        init(
            capturer: FakeKeybindCapturer = FakeKeybindCapturer(), action: KeyAction = .command(.newTab),
            namesDisplaced: Bool = false
        ) {
            self.capturer = capturer
            host.addSubview(anchor)
            begin(action: action, namesDisplaced: namesDisplaced)
        }

        func begin(action: KeyAction = .command(.newTab), namesDisplaced: Bool = false) {
            recorder.begin(
                over: host, near: anchor, action: action, namesDisplaced: namesDisplaced,
                onSaved: { [weak self] _, displaced in
                    self?.events.append(displaced.map { "saved, displacing \($0.owner.token())" } ?? "saved")
                },
                onFailedAfterClose: { [weak self] in self?.events.append("failed: \($0.message)") },
                onClose: { [weak self] in self?.events.append("closed") })
        }

        func answer(_ result: Result<ShortcutWriter.Displacement?, ShortcutWriter.Failure>) {
            answers.removeFirst()(result)
        }

        func press(_ key: TypedKey) throws { capturer.feed(try key.event()) }
    }

    private nonisolated static let chord = KeyChord(command: true, option: true, key: "p")
    private static let chordKey = TypedKey.chord("p", [.command, .option], keyCode: 35)
    private static let takenChordKey = TypedKey.chord("t", .command, keyCode: 17)
    private static let returnKey = TypedKey.returnKey
    private static let failure = ShortcutWriter.Failure(message: "Couldn't write config: disk full")

    private func make(_ edit: ShortcutWriter.Edit, in recording: Recording) throws {
        switch edit {
        case .bind: try recording.press(Self.chordKey)
        case .take: try recording.press(Self.chordKey)
        case .clear: try recording.press(.backspace)
        case .reset: recording.recorder.bubble?.onResetToDefault?()
        }
    }

    @Test(arguments: [ShortcutWriter.Edit.bind(chord), .clear, .reset])
    func aFailedSave_showsItsReason_andListensAgain(_ edit: ShortcutWriter.Edit) throws {
        let recording = Recording()
        try make(edit, in: recording)
        #expect(recording.written == [edit])
        #expect(!recording.capturer.isArmed, "a key pressed during the write is not a second recording")

        recording.answer(.failure(Self.failure))

        #expect(recording.recorder.bubble?.errorText == Self.failure.message)
        #expect(recording.capturer.isArmed)
        #expect(recording.events.isEmpty)

        try recording.press(Self.chordKey)
        #expect(recording.written == [edit, .bind(Self.chord)], "the next try saves")
        recording.recorder.end()
    }

    @Test func aTakenChord_waitsForReturn_thenTakesIt() throws {
        let recording = Recording(action: .command(.closePane))
        try recording.press(Self.takenChordKey)
        #expect(recording.written.isEmpty)
        #expect(recording.recorder.bubble?.errorText == "New Tab will have no shortcut.")

        try recording.press(Self.returnKey)
        #expect(recording.written == [.take(KeyChord(command: true, key: "t"), from: .command(.newTab))])
        recording.answer(.success(.init(chord: KeyChord(command: true, key: "t"), owner: .command(.newTab))))
        #expect(recording.events == ["saved, displacing new_tab"])
        recording.recorder.end()
    }

    @Test func releasingAModifier_keepsThePendingChordVisible() throws {
        let recording = Recording(action: .command(.closePane))
        try recording.press(Self.takenChordKey)
        recording.capturer.feed(try TypedKey.commandUp.event())
        #expect(recording.recorder.bubble?.errorText == "New Tab will have no shortcut.")
        try recording.press(Self.returnKey)
        #expect(recording.written == [.take(KeyChord(command: true, key: "t"), from: .command(.newTab))])
        recording.recorder.end()
    }

    @Test func aRefusedReplacement_dropsThePendingTake() throws {
        let recording = Recording(action: .command(.closePane))
        try recording.press(Self.takenChordKey)
        try recording.press(.chord(" ", .option, keyCode: 49))
        #expect(recording.recorder.bubble?.errorText == "This key can't be a shortcut.")
        try recording.press(Self.returnKey)
        #expect(recording.written.isEmpty)
        recording.recorder.end()
    }

    @Test func anotherChord_replacesAPendingTakenChord() throws {
        let recording = Recording(action: .command(.closePane))
        try recording.press(Self.takenChordKey)
        try recording.press(Self.chordKey)
        #expect(recording.written == [.bind(Self.chord)])
        recording.answer(.success(nil))
        recording.recorder.end()
    }

    @Test func escape_cancelsAPendingTakenChord() throws {
        let recording = Recording(action: .command(.closePane))
        try recording.press(Self.takenChordKey)
        try recording.press(.escape)
        #expect(recording.written.isEmpty)
        #expect(recording.events == ["closed"])
    }

    @Test func aFailedTake_showsItsReason_andListensAgain() throws {
        let recording = Recording(action: .command(.closePane))
        try recording.press(Self.takenChordKey)
        try recording.press(Self.returnKey)
        recording.answer(.failure(Self.failure))
        #expect(recording.recorder.bubble?.errorText == Self.failure.message)
        #expect(recording.capturer.isArmed)
        try recording.press(Self.returnKey)
        #expect(recording.written.count == 1)
        recording.recorder.end()
    }

    @Test func escape_endsListening_afterAFailureToo() throws {
        let recording = Recording()
        try recording.press(Self.chordKey)
        recording.answer(.failure(Self.failure))

        try recording.press(.escape)

        #expect(!recording.capturer.isArmed)
        #expect(recording.recorder.bubble == nil)
        #expect(recording.events == ["closed"])
    }

    @Test func aSavedChord_showsTheNoteBeforeItCloses() throws {
        let recording = Recording()
        try recording.press(Self.chordKey)
        recording.answer(.success(nil))

        #expect(recording.events == ["saved"])
        #expect(recording.recorder.bubble != nil)
        #expect(!recording.capturer.isArmed)
        recording.recorder.end()
        #expect(recording.events == ["saved", "closed"])
    }

    @Test func aSavedReset_closesAtOnce_thenReportsTheCommandThatLostItsShortcut() throws {
        let recording = Recording()
        try make(.reset, in: recording)
        #expect(recording.recorder.bubble != nil, "it waits for the write")
        recording.answer(.success(.init(chord: Self.chord, owner: .command(.closePane))))

        #expect(recording.recorder.bubble == nil)
        #expect(recording.events == ["closed", "saved, displacing close_pane"])
    }

    @Test func aSavedReset_staysOpenToNameTheCommandThatLostItsShortcut_whenAsked() throws {
        let recording = Recording(namesDisplaced: true)
        try make(.reset, in: recording)
        recording.answer(.success(.init(chord: Self.chord, owner: .command(.closePane))))

        #expect(recording.recorder.bubble != nil)
        #expect(
            ShortcutRecorder.displacementNote(.init(chord: Self.chord, owner: .command(.closePane)))
                == "Took \(Self.chord.displayGlyph) from \(CommandCatalog.title(for: .command(.closePane))).")
        #expect(!recording.capturer.isArmed)
        recording.recorder.end()
        #expect(recording.events == ["saved, displacing close_pane", "closed"])
    }

    @Test func aFailureAfterTheRecorderClosed_isReported_andNeverListensAgain() throws {
        let recording = Recording()
        try recording.press(Self.chordKey)
        recording.recorder.end()

        recording.answer(.failure(Self.failure))

        #expect(!recording.capturer.isArmed, "an armed capturer swallows every key in the app")
        #expect(recording.events == ["closed", "failed: \(Self.failure.message)"])
    }

    @Test func aFailureAfterTheRecordersOwnerIsGone_isStillReported() throws {
        let capturer = FakeKeybindCapturer()
        var answer: ShortcutWriter.Completion?
        var failures: [String] = []
        var recorder: ShortcutRecorder? = ShortcutRecorder(capturer: capturer) { answer = $2 }
        recorder?.begin(
            over: nil, near: NSView(), action: .command(.newTab), onSaved: { _, _ in },
            onFailedAfterClose: { failures.append($0.message) }, onClose: {})
        capturer.feed(try Self.chordKey.event())
        recorder?.end()
        recorder = nil

        answer?(.failure(Self.failure))

        #expect(failures == [Self.failure.message])
    }

    @Test(arguments: [ShortcutWriter.Edit.bind(chord), .clear, .reset], [true, false])
    func aSaveAnsweredAfterAnotherWindowStartsRecording_leavesThatRecordingAlone(
        _ edit: ShortcutWriter.Edit, saves: Bool
    ) throws {
        let recording = Recording()
        try make(edit, in: recording)
        let other = Recording(capturer: recording.capturer)

        recording.answer(saves ? .success(nil) : .failure(Self.failure))
        recording.recorder.end()

        #expect(recording.events.contains(saves ? "saved" : "failed: \(Self.failure.message)"))
        #expect(recording.events.contains("closed"))
        try other.press(Self.chordKey)
        #expect(other.written == [.bind(Self.chord)], "the next chord is still the other window's")
        #expect(recording.written == [edit])
        other.recorder.end()
    }

    @Test func oneSaveAtATime() throws {
        let recording = Recording()
        try recording.press(Self.chordKey)

        recording.recorder.save(.clear, to: .command(.newTab)) { _ in }
        recording.recorder.bubble?.onResetToDefault?()
        #expect(recording.written == [.bind(Self.chord)])

        recording.answer(.success(nil))
        #expect(!recording.recorder.isSaving)
        recording.recorder.end()
    }
}
