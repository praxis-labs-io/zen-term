import AVFoundation
import Speech

/// The phone's microphone, as a stream of sound in the form speech recognition takes.
@MainActor
final class Microphone {
    private let engine = AVAudioEngine()
    private var sound: AsyncStream<AnalyzerInput>.Continuation?
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var watching: [Task<Void, Never>] = []
    private var hasEnded = false

    func start(in format: AVAudioFormat) throws -> AsyncStream<AnalyzerInput> {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default)
        try session.setActive(true)
        let (stream, sound) = AsyncStream.makeStream(of: AnalyzerInput.self)
        self.sound = sound
        let natural = engine.inputNode.outputFormat(forBus: 0)
        guard let converter = AVAudioConverter(from: natural, to: format) else { throw CocoaError(.featureUnsupported) }
        converter.primeMethod = .none
        engine.inputNode.installTap(
            onBus: 0, bufferSize: 4_096, format: natural,
            block: Self.passing(through: converter, to: format, into: sound))
        try engine.start()
        stopWhen(AVAudioSession.interruptionNotification)
        stopWhen(.AVAudioEngineConfigurationChange)
        return stream
    }

    func stop() {
        guard !hasEnded else { return }
        hasEnded = true
        for watch in watching { watch.cancel() }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        sound?.finish()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        for waiter in waiting { waiter.resume() }
        waiting = []
    }

    /// Returns once it has stopped.
    func ended() async {
        guard !hasEnded else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func stopWhen(_ news: Notification.Name) {
        watching.append(
            Task { [weak self] in
                for await _ in NotificationCenter.default.notifications(named: news).map({ _ in () }) { self?.stop() }
            })
    }

    /// The audio thread calls this, so it is made outside the main actor.
    private nonisolated static func passing(
        through converter: AVAudioConverter, to format: AVAudioFormat,
        into sound: AsyncStream<AnalyzerInput>.Continuation
    ) -> AVAudioNodeTapBlock {
        { buffer, _ in
            let length = AVAudioFrameCount(
                (Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate).rounded(.up))
            guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: length + 16) else { return }
            nonisolated(unsafe) var next: AVAudioPCMBuffer? = buffer
            converter.convert(to: converted, error: nil) { _, status in
                defer { next = nil }
                status.pointee = next == nil ? .noDataNow : .haveData
                return next
            }
            if converted.frameLength > 0 { sound.yield(AnalyzerInput(buffer: converted)) }
        }
    }
}
