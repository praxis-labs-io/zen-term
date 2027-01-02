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
        let was = AppConfig.state.baseFontSize
        AppConfig.state.baseFontSize = config.fontSize
        AppConfig.state.fontSize = CGFloat(
            fontSizeAfterReload(shown: Double(points), was: Double(was), now: Double(config.fontSize)))
        return config.fontSize != was
    }

    static func step(by delta: CGFloat) {
        AppConfig.state.fontSize = min(max(points + delta, range.lowerBound), range.upperBound)
    }

    static func reset() { AppConfig.state.fontSize = AppConfig.state.baseFontSize }

    static var display: String { noticeFontSize(points: Double(points)) }
}
