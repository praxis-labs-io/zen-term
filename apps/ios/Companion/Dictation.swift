import AVFoundation
import Speech

/// Writes what a person says into a message as they say it. The phone does that itself, and keeps no sound.
@MainActor @Observable
final class Dictation {
    /// Whether this phone can do it at all.
    static let isAvailable = SpeechTranscriber.isAvailable

    private(set) var state = State.off
    /// Why it does not listen, in words.
    private(set) var refusal = ""
    private var listening: Task<Void, Never>?

    /// It is `starting` while it asks for the microphone, and while the phone fetches the language the first time.
    enum State { case off, starting, listening }

    private var microphone: Microphone?

    /// Listens until `stop`, until the person types, or until something else takes the microphone.
    func start(into draft: Draft) {
        guard listening == nil else { return }
        refusal = ""
        listening = Task {
            state = .starting
            await listen(into: draft)
            microphone?.stop()
            microphone = nil
            state = .off
            listening = nil
        }
    }

    /// Stops listening, and waits for the last words to be written.
    func stop() async {
        if let microphone { microphone.stop() } else { listening?.cancel() }
        await listening?.value
    }

    private func listen(into draft: Draft) async {
        guard await AVAudioApplication.requestRecordPermission() else {
            refusal = "ZenTerm needs the microphone. Turn it on for ZenTerm in Settings."
            return
        }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current) else {
            refusal = "This phone cannot write down your language yet."
            return
        }
        do {
            let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
            if let missing = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                try await missing.downloadAndInstall()
            }
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
                refusal = "This phone could not listen. It has no speech recognition for this language."
                return
            }
            guard !Task.isCancelled else { return }
            let microphone = Microphone()
            self.microphone = microphone
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            try await analyzer.start(inputSequence: try microphone.start(in: format))
            state = .listening
            let writing = Task { try await write(transcriber.results, into: draft) }
            await microphone.ended()
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            try await writing.value
        } catch {
            refusal = "This phone could not listen. \(error.localizedDescription)"
        }
    }

    private func write(_ results: some AsyncSequence<SpeechTranscriber.Result, any Error>, into draft: Draft)
        async throws
    {
        let before = draft.text.isEmpty || draft.text.last?.isWhitespace == true ? draft.text : draft.text + " "
        var heard = ""
        var written = draft.text
        for try await result in results {
            guard draft.text == written else {
                microphone?.stop()
                return
            }
            let words = String(result.text.characters)
            if result.isFinal { heard += words }
            written = before + (result.isFinal ? heard : heard + words)
            draft.text = written
        }
    }
}
