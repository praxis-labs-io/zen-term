import AppKit

// Only alpha comes from the production artwork. Both sides of the resolve take color from the same live theme.
final class BrandTile {
    let face = CAGradientLayer()
    private let glow = CAGradientLayer()
    private let mark = CALayer()

    init(_ art: ShowcaseResources.Artwork?) {
        face.mask = CALayer()
        face.mask?.contents = art?.tile
        glow.type = .radial
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 0.89, y: 0.89)
        face.addSublayer(glow)
        mark.mask = CALayer()
        mark.mask?.contents = art?.mark
        face.addSublayer(mark)
    }

    func tint(_ chrome: ChromeTheme) {
        let base = chrome.background.nsColor
        let top = ChromeTheme.surface(tint: chrome.tint(chrome.background, alpha: 0.5), over: chrome.raised(.overlay))
        let bottom = ChromeTheme.surface(tint: chrome.fill(.active), over: base)
        face.colors = [top.cgColor, bottom.cgColor]
        glow.colors = [
            chrome.tint(chrome.accent, alpha: ChromeTheme.border).cgColor,
            chrome.tint(chrome.accent, alpha: 0).cgColor,
        ]
        mark.backgroundColor = chrome.accent.nsColor.cgColor
    }

    func fit(_ bounds: CGRect) {
        guard face.frame != bounds else { return }
        face.frame = bounds
        face.mask?.frame = bounds
        glow.frame = bounds
        mark.frame = bounds
        mark.mask?.frame = bounds
    }
}
