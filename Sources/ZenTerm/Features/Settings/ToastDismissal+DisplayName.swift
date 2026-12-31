import ZenTermCore

extension ToastDismissal {
    var displayName: String {
        switch self {
        case .off: "Off"
        case .sticky: "Sticky"
        case .auto: "Auto"
        }
    }
}
