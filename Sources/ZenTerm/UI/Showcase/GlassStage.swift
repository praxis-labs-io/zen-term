import AppLog
import Metal
import QuartzCore

// Draws any number of glass cards, the first one in front. With no GPU its layer stays empty. It presents with the
// Core Animation transaction, so cards resize in the same frame as the views over them.
final class GlassStage {
    struct Pipeline: Sendable {
        let state: any MTLRenderPipelineState
        let queue: any MTLCommandQueue

        nonisolated init?(source: String) {
            guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
            do {
                let library = try device.makeLibrary(source: source, options: nil)
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = library.makeFunction(name: "glassVertex")
                descriptor.fragmentFunction = library.makeFunction(name: "glassFragment")
                if let target = descriptor.colorAttachments[0] {
                    target.pixelFormat = GlassStage.format
                    target.isBlendingEnabled = true
                    target.sourceRGBBlendFactor = .one
                    target.sourceAlphaBlendFactor = .one
                    target.destinationRGBBlendFactor = .oneMinusSourceAlpha
                    target.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                }
                state = try device.makeRenderPipelineState(descriptor: descriptor)
                self.queue = queue
            } catch {
                Log.error("Glass cards are off: \(error.localizedDescription)", category: .app)
                return nil
            }
        }
    }

    private struct Sheet {
        var center: SIMD2<Float>
        var turn: SIMD2<Float>
        var size: SIMD2<Float>
        var side: Float
        var distance: Float
        var glow: Float
        var firstCover: UInt32
        var covers: UInt32
    }

    private struct Scene {
        var size: SIMD2<Float>
        var reach: Float
        var count: UInt32
    }

    nonisolated private static let format = MTLPixelFormat.bgra8Unorm
    // How far past its edge a card draws its shadow.
    private static let reach: CGFloat = 70
    let layer = CAMetalLayer()
    var palette = GlassPalette(Theme.current.chrome)
    private let pipeline = ShowcaseResources.current?.glass

    init() {
        layer.device = pipeline?.queue.device
        layer.pixelFormat = Self.format
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.isOpaque = false
        layer.presentsWithTransaction = true
    }

    func fit(_ bounds: CGRect, scale: CGFloat) {
        layer.frame = bounds
        layer.contentsScale = scale
        layer.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
    }

    func draw(_ cards: [GlassCard]) {
        guard let pipeline, layer.drawableSize.width >= 1, layer.drawableSize.height >= 1,
            let commands = pipeline.queue.makeCommandBuffer(), let drawable = layer.nextDrawable()
        else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        encode(cards, with: pipeline, into: encoder)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilScheduled()
        drawable.present()
    }

    private func encode(_ cards: [GlassCard], with pipeline: Pipeline, into encoder: any MTLRenderCommandEncoder) {
        var covers: [UInt32] = []
        let sheets = zip(cards, GlassCard.covers(cards, reach: Self.reach)).map { card, above in
            defer { covers += above.map(UInt32.init) }
            return Sheet(
                center: [Float(card.center.x), Float(card.center.y)],
                turn: [Float(cos(card.angle)), Float(sin(card.angle))],
                size: [Float(card.size.width), Float(card.size.height)], side: card.isMirrored ? -1 : 1,
                distance: Float(card.light.distance), glow: Float(card.light.glow), firstCover: UInt32(covers.count),
                covers: UInt32(above.count))
        }
        if covers.isEmpty { covers = [0] }
        let device = pipeline.queue.device
        guard !sheets.isEmpty,
            let sheetBuffer = device.makeBuffer(bytes: sheets, length: MemoryLayout<Sheet>.stride * sheets.count),
            let coverBuffer = device.makeBuffer(bytes: covers, length: MemoryLayout<UInt32>.stride * covers.count)
        else { return }
        var scene = Scene(
            size: [Float(layer.bounds.width), Float(layer.bounds.height)], reach: Float(Self.reach),
            count: UInt32(sheets.count))
        encoder.setRenderPipelineState(pipeline.state)
        encoder.setVertexBuffer(sheetBuffer, offset: 0, index: 0)
        encoder.setVertexBytes(&scene, length: MemoryLayout<Scene>.stride, index: 1)
        encoder.setFragmentBuffer(sheetBuffer, offset: 0, index: 0)
        encoder.setFragmentBytes(&palette, length: MemoryLayout<GlassPalette>.stride, index: 1)
        encoder.setFragmentBuffer(coverBuffer, offset: 0, index: 2)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: sheets.count)
    }
}
