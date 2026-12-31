import ZenTermCore

extension IconStyle {
    var displayName: String {
        switch self {
        case .solid: "Solid"
        case .tinted: "Tinted"
        case .neutral: "Neutral"
        }
    }
}
