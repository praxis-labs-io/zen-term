struct CollaborationDemo {
    enum Step: Int, CaseIterable {
        case request, start, server, starting, ready, open, preview, loaded
        case delegate, checking, checked, review, reviewing, docs, checkingDocs
        case send, received, testing, passed, reply
        case read, report, finished

        var instruction: String? {
            switch self {
            case .start: "zen pane run --split down --wait --output Ready pnpm dev"
            case .open: "zen pane run --name ping --wait curl localhost:3000/health"
            case .delegate: #"zen pane run --name qa --task "GET localhost:3000" pi"#
            case .review: "zen pane run --name diff -- codex review --base main"
            case .docs: #"zen pane run --name docs --task "Check API docs" -- zen agy"#
            case .send: #"zen pane send --pane qa --enter "Test a timeout""#
            case .read: "zen pane read --pane qa --since-task"
            default: nil
            }
        }
    }

    private(set) var step = Step.request
    private(set) var command = ""
    var history: String? {
        switch step {
        case .request, .start, .server, .starting, .ready: nil
        case .open, .preview, .loaded: "✓ Ready at localhost:3000"
        case .delegate, .checking, .checked: "✓ API healthy on localhost:3000"
        case .review, .reviewing: "Pi is checking the API…"
        case .docs, .checkingDocs: "Codex is reviewing the diff…"
        case .send: "Antigravity is checking the docs…"
        case .received, .testing, .passed: "To Pi (qa): Test a timeout"
        case .reply, .read, .report, .finished: "From Pi: Both checks complete."
        }
    }

    var delay: Double? {
        if let instruction = step.instruction {
            if command == instruction { return Motion.Sample.cue }
            if command.last == " " { return Motion.Sample.commandWordGap }
            return command.count.isMultiple(of: 3) ? Motion.Sample.keystroke : Motion.Sample.commandBurst
        }
        switch step {
        case .request, .received, .reply: return Motion.Sample.readingBeat
        case .server, .starting, .preview, .checking: return Motion.Sample.cue
        case .reviewing, .checkingDocs, .checked: return Motion.Sample.commandLaunch
        case .finished: return nil
        default: return Motion.Sample.commandResult
        }
    }

    var showsServer: Bool { reached(.server) && !reached(.report) }
    var showsPreview: Bool { reached(.preview) && !reached(.checking) }
    var showsHelper: Bool { reached(.checking) }
    var showsReport: Bool { reached(.report) }

    struct Job: Equatable {
        enum Program: String, CaseIterable { case pi, codex, agy }
        let program: Program
        let summary: String
        let done: Bool
    }

    var jobs: [Job] {
        guard reached(.checking) else { return [] }
        let task = reached(.passed) ? "2 passed" : reached(.received) ? "Timeout" : "API check"
        var jobs = [Job(program: .pi, summary: "Pi · \(task)", done: reached(.passed))]
        if reached(.reviewing) {
            let done = reached(.received)
            jobs.append(Job(program: .codex, summary: done ? "Codex · Reviewed" : "Codex · Diff", done: done))
        }
        if reached(.checkingDocs) {
            jobs.append(Job(program: .agy, summary: "Antigravity · Docs", done: reached(.reply)))
        }
        return jobs
    }

    static let prompt = "❯ "

    // Plan breaks before typing so a word never jumps between lines as its last letter arrives.
    func inputRows(columns: Int) -> [String] {
        let full = step.instruction ?? command
        guard !full.isEmpty else { return [Self.prompt] }
        var lines = [String(Self.prompt.dropLast())]
        for token in full.matches(of: #/"[^"]*"|\S+/#) {
            let word = token.output
            let last = lines.count - 1
            if lines[last].count + 1 + word.count >= columns {
                lines.append(String(word))
            } else {
                lines[last] += " " + word
            }
        }
        var remaining = Self.prompt.count + command.count
        return lines.compactMap { line in
            guard remaining >= 0 else { return nil }
            defer { remaining -= line.count + 1 }
            return String(line.prefix(remaining))
        }
    }

    func reached(_ other: Step) -> Bool { step.rawValue >= other.rawValue }

    mutating func advance() {
        if let instruction = step.instruction, command != instruction {
            command = String(instruction.prefix(command.count + 1))
        } else if let next = Step(rawValue: step.rawValue + 1) {
            step = next
            if next.instruction != nil { command = "" }
        }
    }

    mutating func finish() {
        step = .finished
        command = Step.read.instruction ?? ""
    }
}
