import AppKit
import TerminalKit

// Why macOS draws nothing of a window, so no page in it animates.
enum HiddenWindow: Equatable {
    case locked, appHidden, minimized, otherSpace, covered

    init?(
        isVisible: Bool, isLocked: Bool, isAppHidden: Bool, isMinimized: Bool, isOnActiveSpace: Bool
    ) {
        guard !isVisible else { return nil }
        switch (isLocked, isAppHidden, isMinimized, isOnActiveSpace) {
        case (true, _, _, _): self = .locked
        case (_, true, _, _): self = .appHidden
        case (_, _, true, _): self = .minimized
        case (_, _, _, false): self = .otherSpace
        default: self = .covered
        }
    }

    init?(_ window: NSWindow) {
        self.init(
            isVisible: window.occlusionState.contains(.visible), isLocked: ScreenWatch.isScreenLocked(),
            isAppHidden: NSApp.isHidden, isMinimized: window.isMiniaturized, isOnActiveSpace: window.isOnActiveSpace)
    }

    var reason: String {
        switch self {
        case .locked: "this Mac's screen is locked"
        case .appHidden: "ZenTerm is hidden"
        case .minimized: "its window is minimized"
        case .otherSpace: "its window is on another space"
        case .covered: "its window is covered or the display is asleep"
        }
    }
}
