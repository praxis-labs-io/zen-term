import TerminalKit
import WorktreeKit

extension GitStatusCategory {
    var tone: ConfirmCardList.Tone {
        switch self {
        case .staged: return .role(\.positive)
        case .modified: return .role(\.warning)
        case .untracked: return .ink(.muted)
        case .renamed: return .role(\.info)
        case .deleted: return .role(\.destructive)
        case .conflicted: return .role(\.destructive)
        }
    }
}
