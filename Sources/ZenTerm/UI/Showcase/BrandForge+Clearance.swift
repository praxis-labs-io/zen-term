import AppKit

extension BrandForge {
    // A spark can cross another arm on the way to its target. Sample all four strokes together, in forge space,
    // so the inward and outward flights fade over the same distance at every window size.
    struct Clearance: Sendable {
        nonisolated private static let side = 512
        private let coverage: [UInt8]

        @concurrent static func prepare(scale: CGFloat, width: CGFloat) async -> Self {
            let paths = BrandForge.mark(scale: scale)
            var pixels = [UInt8](repeating: 0, count: side * side)
            pixels.withUnsafeMutableBytes { bytes in
                guard
                    let context = CGContext(
                        data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
                else { return }
                context.translateBy(x: 0, y: CGFloat(side))
                context.scaleBy(x: 1, y: -1)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                // Leave half a stroke of clear space around the ink for the spark's radius.
                let steps = Int(ceil(width))
                for step in 1...steps {
                    let t = CGFloat(step) / CGFloat(steps)
                    context.setStrokeColor(gray: t * t * (3 - 2 * t), alpha: 1)
                    context.setLineWidth(2 * width * (2 - t))
                    for path in paths { context.addPath(path) }
                    context.strokePath()
                }
            }
            return Self(coverage: pixels)
        }

        func fade(_ dot: CALayer) {
            let point = dot.position
            guard point.x >= 0, point.y >= 0, point.x < CGFloat(Self.side), point.y < CGFloat(Self.side) else { return }
            let value = coverage[Int(point.y) * Self.side + Int(point.x)]
            if value != 0 { dot.opacity *= 1 - Float(value) / 255 }
        }
    }
}
