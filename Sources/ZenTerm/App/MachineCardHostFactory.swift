import TerminalKit

@MainActor
enum MachineCardHostFactory {
    static func make(
        owner: WindowController, actions: MachineFormOverlay.Actions,
        leaveSettings: @escaping (@escaping () -> Void) -> Void,
        reopenSettings: @escaping (String?, String?) -> Void
    ) -> MachineCards.Host {
        MachineCards.Host(
            actions: actions, machines: { [weak owner] in owner?.listMachines?() ?? [] },
            present: { [weak owner] card in
                leaveSettings {
                    owner?.closeModal()
                    owner?.presentModal(card, kind: .machineForm)
                }
            },
            presentWithoutLeaving: { [weak owner] card in
                owner?.closeModal()
                owner?.presentModal(card, kind: .machineForm)
            },
            close: { [weak owner] in owner?.closeModal() },
            showToast: { [weak owner] in owner?.showToast($0) },
            openSettings: { focus in reopenSettings(focus, nil) },
            openSettingsEditor: { focus, draftName in reopenSettings(focus, draftName) })
    }
}
