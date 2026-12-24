import AppKit

// Scratch covers the whole tab. Lift the two traveling layers, not the tab and its stationary panes.
final class PaneFlightLayerLift {
    private let stage = CALayer()
    private let layer: CALayer
    private let parent: CALayer
    private let index: Int

    init?(_ layer: CALayer, to scope: CALayer, z: CGFloat) {
        guard let parent = layer.superlayer,
            let index = parent.sublayers?.firstIndex(where: { $0 === layer })
        else { return nil }
        self.layer = layer
        self.parent = parent
        self.index = index
        stage.bounds = parent.bounds
        stage.anchorPoint = .zero
        stage.position = scope.convert(parent.bounds, from: parent).origin
        stage.isGeometryFlipped = parent.isGeometryFlipped
        stage.zPosition = z
        scope.addSublayer(stage)
        stage.addSublayer(layer)
    }

    func restore() {
        if layer.superlayer === stage {
            let insertion = min(index, parent.sublayers?.count ?? 0)
            parent.insertSublayer(layer, at: UInt32(insertion))
        }
        stage.removeFromSuperlayer()
    }
}
