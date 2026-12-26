import Foundation

enum ModalKind {
    case repoPicker, commandPalette, agentPicker, movePane, moveTab, workspaceForm, settings, toolFloatForm
    case worktreeForm, machineForm, updateDialog

    var selfToggle: ReservedChord? {
        switch self {
        case .repoPicker: return .toggleRepoPicker
        case .commandPalette: return .toggleCommandPalette
        case .agentPicker: return .toggleAgentPicker
        case .movePane: return .movePaneTo
        case .moveTab: return .moveTabTo
        case .settings: return nil
        case .workspaceForm, .toolFloatForm, .worktreeForm, .machineForm, .updateDialog:
            return nil
        }
    }

    // Over the agent picker it would end an agent the person has only selected.
    func ignoresFromZen(_ action: ReservedChord) -> Bool {
        self == .agentPicker && action == .closePane
    }

    func canReplace(with chord: ReservedChord) -> Bool {
        switch chord {
        case .toggleRepoPicker, .toggleCommandPalette, .toggleAgentPicker, .movePaneTo, .moveTabTo, .openSettings,
            .toggleToolFloat, .reportIssue, .newTool:
            return !isForm
        default: return false
        }
    }

    var isForm: Bool {
        switch self {
        case .repoPicker, .commandPalette, .agentPicker, .movePane, .moveTab, .settings, .updateDialog: return false
        case .workspaceForm, .toolFloatForm, .worktreeForm, .machineForm:
            return true
        }
    }
}
