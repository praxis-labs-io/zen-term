import AppKit

extension WindowFormsCoordinator {
    func leaveSettings(through continuation: @escaping () -> Void) -> Bool {
        guard let settings = owner.modal?.overlay as? SettingsOverlay else { return false }
        settings.leave(through: continuation)
        return true
    }
}
