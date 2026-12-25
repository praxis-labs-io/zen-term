import AppKit

enum BrandHalo {
    static func make() -> CAGradientLayer {
        let halo = CAGradientLayer()
        halo.type = .radial
        halo.startPoint = CGPoint(x: 0.5, y: 0.5)
        halo.endPoint = CGPoint(x: 1, y: 1)
        halo.locations = [0, 0.52, 1]
        tint(halo)
        return halo
    }

    static func tint(_ halo: CAGradientLayer) {
        let chrome = Theme.current.chrome
        let contrast = ShowcaseGradient(chrome).contrast
        halo.colors = [0.16, 0.06, 0].map { chrome.tint(chrome.accent, alpha: $0 * contrast).cgColor }
    }
}
