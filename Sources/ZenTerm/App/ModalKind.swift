import Foundation

enum ModalKind {
    case repoPicker, commandPalette, agentPicker, workspaceForm, settings, toolFloatForm, reportIssue
    case renameTab, renameWorkspace, worktreeForm, machineForm, updateNotes

    var selfToggle: KeyInterceptor.ReservedChord? {
        switch self {
        case .repoPicker: return .toggleRepoPicker
        case .commandPalette: return .toggleCommandPalette
        case .agentPicker: return .toggleAgentPicker
        case .settings: return .openSettings
        case .renameWorkspace: return .renameWorkspace
        case .workspaceForm, .toolFloatForm, .reportIssue, .renameTab, .worktreeForm, .machineForm,
            .updateNotes:
            return nil
        }
    }

    // Over the agent picker it would end an agent the person has only selected.
    func ignoresFromZen(_ action: KeyInterceptor.ReservedChord) -> Bool {
        self == .agentPicker && action == .closePane
    }

    var isForm: Bool {
        switch self {
        case .repoPicker, .commandPalette, .agentPicker, .settings, .updateNotes: return false
        case .workspaceForm, .toolFloatForm, .reportIssue, .renameTab, .renameWorkspace, .worktreeForm,
            .machineForm:
            return true
        }
    }
}
