struct CollaborationDemo {
    enum Step: Int {
        case request, start, server, ready, open, preview, delegate, testing, result, finished
    }

    private(set) var step = Step.request
    var delay: Double? {
        switch step {
        case .request: 2.4
        case .start, .open, .delegate: 1.15
        case .server: 0.85
        case .ready, .preview, .result: 1.65
        case .testing: 2.2
        case .finished: nil
        }
    }

    var command: String? {
        switch step {
        case .start, .server, .ready: "zen pane run --split down -- pnpm dev"
        case .open, .preview: "zen pane open localhost:3000 --drawer right"
        case .delegate, .testing: #"zen pane run --name tests --task "Run pnpm test" pi"#
        case .request, .result, .finished: nil
        }
    }

    var showsServer: Bool { step.rawValue >= Step.server.rawValue }
    var showsPreview: Bool { step.rawValue >= Step.preview.rawValue }
    var showsHelper: Bool { step.rawValue >= Step.testing.rawValue }
    var testsPassed: Bool { step.rawValue >= Step.result.rawValue }

    mutating func advance() {
        if let next = Step(rawValue: step.rawValue + 1) { step = next }
    }

    mutating func finish() { step = .finished }
}
