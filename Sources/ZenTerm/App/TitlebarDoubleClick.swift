// What a double-click on the titlebar does, as System Settings holds it in `AppleActionOnDoubleClick`.
enum TitlebarDoubleClick: Equatable {
    case zoom, minimize, nothing

    // Unset is the system's default, which zooms. `Fill` is the newer name for it.
    init(setting: String?) {
        switch setting {
        case "Minimize": self = .minimize
        case "None": self = .nothing
        default: self = .zoom
        }
    }
}
