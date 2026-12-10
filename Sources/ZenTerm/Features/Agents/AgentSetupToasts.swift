import AgentSetup
import Foundation

// The offers to teach Claude Code and Pi to use zen when one starts, and what setting it up or updating it answers.
final class AgentSetupToasts {
    private let toasts: () -> ToastPresenter?
    private let claudeOffer: () -> ClaudeSetupOffer?
    private let piOffer: () -> PiSetupOffer?

    init(
        toasts: @escaping () -> ToastPresenter?, claudeOffer: @escaping () -> ClaudeSetupOffer?,
        piOffer: @escaping () -> PiSetupOffer?
    ) {
        self.toasts = toasts
        self.claudeOffer = claudeOffer
        self.piOffer = piOffer
    }

    struct AgentSetupPrompt {
        let title: String
        let message: String
        let confirm: String
        let decline: String

        var content: ToastContent { ToastContent(variant: .info, title: title, message: message) }

        func actions(confirmed: @escaping () -> Void, declined: @escaping () -> Void) -> [ToastAction] {
            [
                ToastAction(title: confirm, kind: .primary, run: confirmed),
                ToastAction(title: decline, kind: .cancel, run: declined),
            ]
        }
    }

    static let claudeSetUpToast = ToastContent(
        variant: .positive, title: "Claude Code Can Use zen", message: "New Claude sessions load the zen skill.")

    static let claudeUpdatedToast = ToastContent(
        variant: .info, title: "Updated zen for Claude Code", message: "New Claude sessions load it.")

    static func claudeSetupFailureToast(title: String, reason: String) -> ToastContent {
        ToastContent(variant: .warning, title: title, message: reason)
    }

    static let piSetUpToast = ToastContent(
        variant: .positive, title: "Pi Can Use zen", message: "New Pi sessions load the zen skill.")

    static let piUpdatedToast = ToastContent(
        variant: .info, title: "Updated zen for Pi", message: "New Pi sessions load it.")

    static func piSetupFailureToast(title: String, reason: String) -> ToastContent {
        ToastContent(variant: .warning, title: title, message: reason)
    }

    static func claudeSetupOffer(in folder: String) -> AgentSetupPrompt {
        AgentSetupPrompt(
            title: "Teach Claude Code to Use zen?", message: claudeSetupOfferMessage(in: folder),
            confirm: "Set Up", decline: "Don't Ask Again")
    }

    static let claudeUpdateOffer = AgentSetupPrompt(
        title: "Update zen for Claude Code?", message: claudeUpdateOfferMessage, confirm: "Update",
        decline: "Skip This Version")

    static func piSetupOffer(in folder: String) -> AgentSetupPrompt {
        AgentSetupPrompt(
            title: "Teach Pi to Use zen?", message: piSetupOfferMessage(in: folder),
            confirm: "Set Up", decline: "Don't Ask Again")
    }

    static let piUpdateOffer = AgentSetupPrompt(
        title: "Update zen for Pi?", message: piUpdateOfferMessage, confirm: "Update",
        decline: "Skip This Version")

    func showClaudeStartup(_ startup: ClaudeCodeSetup.Startup) {
        switch startup {
        case .notInstalled:
            presentClaudeSetupPrompt(
                Self.claudeSetupOffer(in: ClaudeCodeSetup.folderName),
                onConfirmed: { [weak self] in self?.showClaudeSetupResult($0) },
                onDeclined: { [weak self] in self?.claudeOffer()?.declineForGood() })
        case .edited(let version):
            presentClaudeSetupPrompt(
                Self.claudeUpdateOffer,
                onConfirmed: { [weak self] in self?.showClaudeUpdateResult($0) },
                onDeclined: { [weak self] in self?.claudeOffer()?.skipUpdate(to: version) })
        case .updated:
            showClaudeUpdated()
        case .updateFailed(let error):
            showClaudeSetupFailure(error, title: Self.claudeUpdateFailedTitle)
        case .current:
            break
        }
    }

    private func presentClaudeSetupPrompt(
        _ prompt: AgentSetupPrompt,
        onConfirmed: @escaping (Result<ClaudeSetup.State, ClaudeSetupError>) -> Void,
        onDeclined: @escaping () -> Void
    ) {
        weak var toast: ToastView?
        let actions = prompt.actions(
            confirmed: { [weak self] in
                toast.map { self?.toasts()?.dismiss($0) }
                ClaudeCodeSetup.refresh(applying: .install, completion: onConfirmed)
            },
            declined: { [weak self] in
                toast.map { self?.toasts()?.dismiss($0) }
                onDeclined()
            })
        guard let shown = toasts()?.showSticky(prompt.content, actions: actions, showsClose: true) else { return }
        shown.onClose = { [weak self, weak shown] in shown.map { self?.toasts()?.dismiss($0) } }
        toast = shown
    }

    // Two lines because each has to fit `ToastView.messageMaxWidth` on its own.
    static func claudeSetupOfferMessage(in folder: String) -> String {
        "The zen skill and a session hook,\nin \(folder)"
    }

    // Two lines because each has to fit `ToastView.messageMaxWidth` on its own.
    static let claudeUpdateOfferMessage = "Your zen setup has changes, and\nupdating replaces them."

    private func showClaudeSetupResult(_ result: Result<ClaudeSetup.State, ClaudeSetupError>) {
        switch result {
        case .success:
            toasts()?.show(Self.claudeSetUpToast)
        case .failure(let error):
            showClaudeSetupFailure(error, title: "Couldn't Set Up Claude Code")
        }
    }

    private func showClaudeUpdateResult(_ result: Result<ClaudeSetup.State, ClaudeSetupError>) {
        switch result {
        case .success: showClaudeUpdated()
        case .failure(let error): showClaudeSetupFailure(error, title: Self.claudeUpdateFailedTitle)
        }
    }

    static let claudeUpdateFailedTitle = "Couldn't Update zen"

    private func showClaudeUpdated() {
        toasts()?.show(Self.claudeUpdatedToast)
    }

    private func showClaudeSetupFailure(_ error: ClaudeSetupError, title: String) {
        guard
            let shown = toasts()?.showSticky(
                Self.claudeSetupFailureToast(title: title, reason: error.message), actions: [], showsClose: true)
        else { return }
        shown.onClose = { [weak self, weak shown] in shown.map { self?.toasts()?.dismiss($0) } }
    }

    func showPiStartup(_ startup: PiCodeSetup.Startup) {
        switch startup {
        case .notInstalled:
            presentPiSetupPrompt(
                Self.piSetupOffer(in: PiCodeSetup.folderName),
                onConfirmed: { [weak self] in self?.showPiSetupResult($0) },
                onDeclined: { [weak self] in self?.piOffer()?.declineForGood() })
        case .edited(let version):
            presentPiSetupPrompt(
                Self.piUpdateOffer,
                onConfirmed: { [weak self] in self?.showPiUpdateResult($0) },
                onDeclined: { [weak self] in self?.piOffer()?.skipUpdate(to: version) })
        case .updated:
            showPiUpdated()
        case .updateFailed(let error):
            showPiSetupFailure(error, title: Self.piUpdateFailedTitle)
        case .current:
            break
        }
    }

    private func presentPiSetupPrompt(
        _ prompt: AgentSetupPrompt,
        onConfirmed: @escaping (Result<PiSetup.State, PiSetupError>) -> Void,
        onDeclined: @escaping () -> Void
    ) {
        weak var toast: ToastView?
        let actions = prompt.actions(
            confirmed: { [weak self] in
                toast.map { self?.toasts()?.dismiss($0) }
                PiCodeSetup.refresh(applying: .install, completion: onConfirmed)
            },
            declined: { [weak self] in
                toast.map { self?.toasts()?.dismiss($0) }
                onDeclined()
            })
        guard let shown = toasts()?.showSticky(prompt.content, actions: actions, showsClose: true) else { return }
        shown.onClose = { [weak self, weak shown] in shown.map { self?.toasts()?.dismiss($0) } }
        toast = shown
    }

    static func piSetupOfferMessage(in folder: String) -> String {
        "The zen skill and a Pi extension,\nin \(folder)"
    }

    static let piUpdateOfferMessage = "Your zen setup has changes, and\nupdating replaces them."

    private func showPiSetupResult(_ result: Result<PiSetup.State, PiSetupError>) {
        switch result {
        case .success:
            toasts()?.show(Self.piSetUpToast)
        case .failure(let error):
            showPiSetupFailure(error, title: "Couldn't Set Up Pi")
        }
    }

    private func showPiUpdateResult(_ result: Result<PiSetup.State, PiSetupError>) {
        switch result {
        case .success: showPiUpdated()
        case .failure(let error): showPiSetupFailure(error, title: Self.piUpdateFailedTitle)
        }
    }

    static let piUpdateFailedTitle = "Couldn't Update zen for Pi"

    private func showPiUpdated() {
        toasts()?.show(Self.piUpdatedToast)
    }

    private func showPiSetupFailure(_ error: PiSetupError, title: String) {
        guard
            let shown = toasts()?.showSticky(
                Self.piSetupFailureToast(title: title, reason: error.message), actions: [], showsClose: true)
        else { return }
        shown.onClose = { [weak self, weak shown] in shown.map { self?.toasts()?.dismiss($0) } }
    }
}
