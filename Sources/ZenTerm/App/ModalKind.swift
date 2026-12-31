import Foundation
import ZenTermCore

enum ModalKind {
    case repoPicker, commandPalette, agentPicker, movePane, moveTab, workspaceForm, settings, toolFloatForm
    case worktreeForm, machineForm, updateDialog

    var selfToggle: KeyAction? {
        switch self {
        case .repoPicker: return .command(.toggleWorkspacePicker)
        case .commandPalette: return .command(.toggleCommandPalette)
        case .agentPicker: return .command(.toggleAgentPicker)
        case .movePane: return .command(.movePaneTo)
        case .moveTab: return .command(.moveTabTo)
        case .settings: return nil
        case .workspaceForm, .toolFloatForm, .worktreeForm, .machineForm, .updateDialog:
            return nil
        }
    }

    // Over the agent picker it would end an agent the person has only selected.
    func ignoresFromZen(_ action: KeyAction) -> Bool {
        self == .agentPicker && action == .command(.closePane)
    }

    func canReplace(with chord: KeyAction) -> Bool {
        switch chord {
        case .toggleFloat, .command(.openSettings), .command(.reportIssue), .command(.newToolFloat): return !isForm
        default: return chord.opensPalette && !isForm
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
