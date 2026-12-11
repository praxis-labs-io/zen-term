import Foundation

// The kind of computer a machine is, read from its name until machines report it, for its tile's glyph.
enum MachineKind: Equatable {
    case laptop, desktop, server, drive, board

    init(name: String) {
        let words = Set(name.lowercased().split { !$0.isLetter }.map(String.init))
        let has = { (hints: Set<String>) in !words.isDisjoint(with: hints) }
        if has(["air", "pro", "book", "macbook", "laptop"]) {
            self = .laptop
        } else if has(["studio", "mini", "imac", "desk", "desktop"]) {
            self = .desktop
        } else if has(["nas", "drive", "disk", "storage"]) {
            self = .drive
        } else if has(["pi", "board", "jetson"]) {
            self = .board
        } else {
            self = .server
        }
    }

    var mark: String {
        switch self {
        case .laptop: return "laptop"
        case .desktop: return "monitor"
        case .server: return "server"
        case .drive: return "hard-drive"
        case .board: return "cpu"
        }
    }
}
