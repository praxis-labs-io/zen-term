import CoreGraphics
import ZenTermCore

/// Re-pushed after every reload: libghostty drops config font size for a surface once it was given an explicit size.
enum SessionFontSize {
    static let range: ClosedRange<CGFloat> = {
        let range = ConfigRange.of("font-size")
        return CGFloat(range.lowerBound)...CGFloat(range.upperBound)
    }()

    static var points: CGFloat { AppConfig.state.fontSize }

    static func seed(from config: GeneralConfig) {
        AppConfig.state.baseFontSize = config.fontSize
        AppConfig.state.fontSize = config.fontSize
    }

    @discardableResult
    static func reseedIfBaseChanged(from config: GeneralConfig) -> Bool {
        guard config.fontSize != AppConfig.state.baseFontSize else { return false }
        seed(from: config)
        return true
    }

    static func step(by delta: CGFloat) {
        AppConfig.state.fontSize = min(max(points + delta, range.lowerBound), range.upperBound)
    }

    static func reset() { AppConfig.state.fontSize = AppConfig.state.baseFontSize }

    static var display: String {
        points == points.rounded()
            ? "\(Int(points))pt"
            : "\(points)pt"
    }
}
