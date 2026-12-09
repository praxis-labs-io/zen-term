import ControlProtocol
import Foundation

// One login's askpass: the token its ssh carries, the one question ssh waits on, and the answer that goes back.
@MainActor
final class MachineAskpass {
    typealias Reply = (Result<AskpassAnswer, ControlError>) -> Void
    typealias After = (_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> Void

    private struct Asked: Equatable {
        let prompt: String
        let sshPID: Int?
    }

    private struct PendingAnswer {
        let asked: Asked
        let ticket: Int
        let reply: Reply
    }

    let token: String
    private(set) var question: MachineLoginQuestion?
    var onQuestionChange: ((MachineLoginQuestion?) -> Void)?

    private let after: After
    private var pendingAnswer: PendingAnswer?
    private var lastAnswered: Asked?
    private var questionsAsked = 0
    private(set) var hasEnded = false

    init(token: String = MachineAskpass.mintToken(), after: @escaping After) {
        self.token = token
        self.after = after
    }

    // A constant-time compare, so a guess learns nothing from how long the refusal took.
    func accepts(_ token: String) -> Bool {
        guard !hasEnded else { return false }
        let expected = Array(self.token.utf8)
        let given = Array(token.utf8)
        guard expected.count == given.count else { return false }
        return zip(expected, given).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    func ask(_ prompt: String, sshPID: Int?, hangup: ControlHangup, reply: @escaping Reply) {
        settle(.failure(ControlError(.failed, "ssh asked another question first.")))
        let asked = Asked(prompt: prompt, sshPID: sshPID)
        let parsed = MachineLoginPrompt.parse(prompt)
        let repeats: Bool
        if case .secret = parsed { repeats = asked == lastAnswered } else { repeats = false }
        questionsAsked += 1
        let ticket = questionsAsked
        pendingAnswer = PendingAnswer(asked: asked, ticket: ticket, reply: reply)
        let question = MachineLoginQuestion(prompt: parsed, isRetry: repeats)
        self.question = question
        hangup.onHangup { [weak self] in self?.withdraw(ticket) }
        after(TimeInterval(ControlWire.longestLoginAnswer)) { [weak self] in self?.withdraw(ticket) }
        if pendingAnswer?.ticket == ticket { onQuestionChange?(question) }
    }

    func answer(_ answer: AskpassAnswer) {
        guard let pending = pendingAnswer else { return }
        lastAnswered = pending.asked
        settle(.success(answer))
    }

    func trustHostKey() { answer(AskpassAnswer("yes")) }

    // ssh reads a failed askpass as no, and stops the login.
    func decline() { settle(.failure(ControlError(.failed, "The question was declined."))) }

    func end() {
        hasEnded = true
        lastAnswered = nil
        settle(.failure(ControlError(.failed, "The ssh login ended.")))
    }

    private func withdraw(_ ticket: Int) {
        guard pendingAnswer?.ticket == ticket else { return }
        settle(.failure(ControlError(.failed, "ssh stopped waiting for the answer.")))
    }

    private func settle(_ result: Result<AskpassAnswer, ControlError>) {
        guard let pending = pendingAnswer else { return }
        pendingAnswer = nil
        question = nil
        pending.reply(result)
        onQuestionChange?(nil)
    }

    // SystemRandomNumberGenerator is the system's CSPRNG on Darwin.
    nonisolated static func mintToken() -> String {
        (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
    }
}
