import AgentSetup
import Foundation

final class AgentSetupToasts {
    private let toasts: () -> ToastPresenter?
    private let offer: () -> AgentSetupOffer?

    init(toasts: @escaping () -> ToastPresenter?, offer: @escaping () -> AgentSetupOffer?) {
        self.toasts = toasts
        self.offer = offer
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

    static func setUpToast(for agent: ManagedAgent) -> ToastContent {
        let message =
            switch agent {
            case .claude: "New Claude sessions load the zen skill."
            case .pi: "New Pi sessions know how to use zen.\nRun /reload in open ones."
            case .agy: "New Antigravity sessions\nload the zen skill."
            }
        return ToastContent(variant: .positive, title: "\(agent.displayName) Can Use zen", message: message)
    }

    static func updatedToast(for agent: ManagedAgent) -> ToastContent {
        let message =
            switch agent {
            case .claude: "New Claude sessions load it."
            case .pi: "New Pi sessions load it.\nRun /reload in open ones."
            case .agy: "New Antigravity sessions load it."
            }
        return ToastContent(variant: .info, title: "Updated zen for \(agent.displayName)", message: message)
    }

    static func keptSkillToast() -> ToastContent {
        ToastContent(
            variant: .warning, title: "Pi Has Another zen Skill",
            message:
                "The extension is installed. Move\nskills/zen/SKILL.md aside, then run\n/reload in open Pi sessions.")
    }

    static func failureToast(title: String, reason: String) -> ToastContent {
        ToastContent(variant: .warning, title: title, message: reason)
    }

    static func setupPrompt(for agent: ManagedAgent, in folder: String) -> AgentSetupPrompt {
        let message =
            switch agent {
            case .claude: "The zen skill and a session hook,\nin \(folder)"
            case .pi: "A Pi extension, in \(folder)"
            case .agy: "Install the zen skill and session hook\nin Antigravity's plugin folder."
            }
        return AgentSetupPrompt(
            title: "Teach \(agent.displayName) to Use zen?", message: message,
            confirm: "Set Up", decline: "Don't Ask Again")
    }

    static func updatePrompt(for agent: ManagedAgent) -> AgentSetupPrompt {
        AgentSetupPrompt(
            title: "Update zen for \(agent.displayName)?",
            message: agent == .pi
                ? "Updating replaces the extension. It\nremoves an unchanged old skill and\nkeeps one with edits."
                : "Your zen setup has changes, and\nupdating replaces them.",
            confirm: "Update", decline: "Skip This Version")
    }

    static func updateFailedTitle(for agent: ManagedAgent) -> String {
        agent == .claude ? "Couldn't Update zen" : "Couldn't Update zen for \(agent.displayName)"
    }

    func showStartup(_ startup: AgentCodeSetup.Startup, for agent: ManagedAgent) {
        switch startup {
        case .notInstalled:
            presentPrompt(Self.setupPrompt(for: agent, in: AgentCodeSetup.folderName(for: agent)), for: agent) {
                [weak self] in self?.offer()?.decline(agent)
            }
        case .edited(let version):
            presentPrompt(Self.updatePrompt(for: agent), for: agent, updating: true) {
                [weak self] in self?.offer()?.skipUpdate(for: agent, to: version)
            }
        case .updated(let keptSkill):
            if keptSkill {
                _ = showSticky(Self.keptSkillToast(), actions: [])
            } else {
                toasts()?.show(Self.updatedToast(for: agent))
            }
        case .updateFailed(let error):
            showFailure(error, title: Self.updateFailedTitle(for: agent))
        case .current:
            break
        }
    }

    private func presentPrompt(
        _ prompt: AgentSetupPrompt, for agent: ManagedAgent, updating: Bool = false,
        onDeclined: @escaping () -> Void
    ) {
        weak var toast: ToastView?
        let actions = prompt.actions(
            confirmed: { [weak self] in
                toast.map { self?.toasts()?.dismiss($0) }
                AgentCodeSetup.refresh(agent, applying: .install) { [weak self] result in
                    switch result {
                    case .success(.conflict):
                        _ = self?.showSticky(Self.keptSkillToast(), actions: [])
                    case .success:
                        self?.toasts()?.show(updating ? Self.updatedToast(for: agent) : Self.setUpToast(for: agent))
                    case .failure(let error):
                        let title =
                            updating ? Self.updateFailedTitle(for: agent) : "Couldn't Set Up \(agent.displayName)"
                        self?.showFailure(error, title: title)
                    }
                }
            },
            declined: { [weak self] in
                toast.map { self?.toasts()?.dismiss($0) }
                onDeclined()
            })
        toast = showSticky(prompt.content, actions: actions)
    }

    private func showFailure(_ error: AgentSetupError, title: String) {
        _ = showSticky(Self.failureToast(title: title, reason: error.message), actions: [])
    }

    private func showSticky(_ content: ToastContent, actions: [ToastAction]) -> ToastView? {
        guard let shown = toasts()?.showSticky(content, actions: actions, showsClose: true) else { return nil }
        shown.onClose = { [weak self, weak shown] in shown.map { self?.toasts()?.dismiss($0) } }
        return shown
    }
}
