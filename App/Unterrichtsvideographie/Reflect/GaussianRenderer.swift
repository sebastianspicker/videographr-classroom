import CoreGraphics
import ExperimentalResearch
import Metal

/// Draws one scene with Metal, without UIKit, so that the macOS check runs the same code.
/// Splats, source frame and the recording camera's depth are uploaded once per scene; a new
/// camera only changes a small uniform block and, when it turns, the draw order.
@MainActor
final class GaussianRenderer {
    enum RendererError: Error { case unavailable, outOfMemory }

    private struct Resources {
        let device: MTLDevice
        let commandQueue: MTLCommandQueue
        let surface: MTLRenderPipelineState
        let cloud: MTLRenderPipelineState
        let final: MTLRenderPipelineState
    }

    /// Mirrors `SurfaceSplat` in the shader source.
    private struct SurfaceSplat {
        var positionOpacity: SIMD4<Float>
        /// Tangent in xyz; w is 1 beside an occlusion edge.
        var tangentU: SIMD4<Float>
        /// Tangent in xyz; w is the source-view footprint area.
        var tangentV: SIMD4<Float>
        /// Texture centre in xy, texture offset per standard deviation in zw.
        var texture: SIMD4<Float>
    }

    /// Mirrors `GaussianView` in the shader source.
    private struct View {
        var right, up, forward, position: SIMD4<Float>
        var scale, viewport: SIMD2<Float>
        var nearClip = GaussianProjection.nearClip
        var maximumSigma = GaussianProjection.maximumSigma
        var minimumVariance = GaussianProjection.minimumVariance
        var marksUncertainty: Float
        var hatchPeriod: Float
    }

    private struct Layers {
        let light: MTLTexture
        let depth: MTLTexture
    }

    private struct LoadedScene {
        let lens: GaussianLens
        let isCloud: Bool
        let splats: MTLBuffer
        let count: Int
        let sourceOrder: MTLBuffer
        var order: MTLBuffer
        let source: MTLTexture?
        let front: Layers
        var hasFront = false
    }

    static let targetFormat = MTLPixelFormat.bgra8Unorm
    /// Longer side of the recording camera's depth picture.
    private static let frontSize: Float = 960
    /// Shader compilation is the slowest setup step; the pipelines hold no scene data.
    private static var sharedResources: Resources?

    private let resources: Resources
    private var scene: LoadedScene?
    private var layers: Layers?

    var device: MTLDevice { resources.device }

    init() throws {
        if let shared = Self.sharedResources {
            resources = shared
            return
        }
        guard let device = MTLCreateSystemDefaultDevice(), let commandQueue = device.makeCommandQueue() else {
            throw RendererError.unavailable
        }
        let library = try device.makeLibrary(source: GaussianShaders.source, options: nil)
        func splatPipeline(_ kind: String) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "\(kind)Vertex")
            descriptor.fragmentFunction = library.makeFunction(name: "\(kind)Fragment")
            for index in 0..<2 {
                guard let attachment = descriptor.colorAttachments[index] else { continue }
                attachment.pixelFormat = .rgba16Float
                attachment.isBlendingEnabled = true
                attachment.sourceRGBBlendFactor = .one
                attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
                attachment.sourceAlphaBlendFactor = .one
                attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        let final = MTLRenderPipelineDescriptor()
        final.vertexFunction = library.makeFunction(name: "finalVertex")
        final.fragmentFunction = library.makeFunction(name: "finalFragment")
        final.colorAttachments[0].pixelFormat = Self.targetFormat
        let created = Resources(device: device, commandQueue: commandQueue, surface: try splatPipeline("surface"),
                                cloud: try splatPipeline("cloud"), final: try device.makeRenderPipelineState(descriptor: final))
        Self.sharedResources = created
        resources = created
    }

    /// `sourceOrder` is the draw order for the recording camera.
    func load(_ scene: GaussianScene, sourceImage: CGImage, sourceOrder: [UInt32]) throws {
        clear()
        let isCloud: Bool, splats: MTLBuffer?, source: MTLTexture?
        switch scene {
        case let .surface(surface):
            isCloud = false
            splats = makeBuffer(surface.points.map { point in
                SurfaceSplat(
                    positionOpacity: SIMD4(point.x, point.y, point.z, point.opacity),
                    tangentU: SIMD4(point.tangentU, point.isOcclusionEdge ? 1 : 0),
                    tangentV: SIMD4(point.tangentV, point.sourceFootprintArea),
                    texture: SIMD4(lowHalf: point.textureCenter, highHalf: point.textureStep)
                )
            })
            source = makeTexture(sourceImage)
            guard source != nil else { throw RendererError.outOfMemory }
        case let .cloud(cloud):
            isCloud = true
            splats = makeBuffer(cloud.splats)
            source = nil
        }
        let tangent = scene.lens.tangent, longer = max(tangent.x, tangent.y)
        let width = max(1, Int(Self.frontSize * tangent.x / longer)), height = max(1, Int(Self.frontSize * tangent.y / longer))
        guard let splats, let order = makeBuffer(sourceOrder), let front = makeLayers(width: width, height: height) else {
            throw RendererError.outOfMemory
        }
        self.scene = LoadedScene(lens: scene.lens, isCloud: isCloud, splats: splats, count: sourceOrder.count,
                                 sourceOrder: order, order: order, source: source, front: front)
    }

    func setOrder(_ order: [UInt32]) throws {
        guard let count = scene?.count, order.count == count else { return }
        guard let buffer = makeBuffer(order) else { throw RendererError.outOfMemory }
        scene?.order = buffer
    }

    /// Encodes one picture into `target`, which has `targetFormat`. Returns nil without a scene.
    func draw(_ frame: GaussianViewFrame, marksUncertainty: Bool, hatchPeriod: Float, into target: MTLTexture) throws -> MTLCommandBuffer? {
        guard var scene else { return nil }
        if layers?.light.width != target.width || layers?.light.height != target.height {
            layers = makeLayers(width: target.width, height: target.height)
        }
        guard let layers, let command = resources.commandQueue.makeCommandBuffer() else { throw RendererError.outOfMemory }
        func view(_ frame: GaussianViewFrame, _ texture: MTLTexture) -> View {
            View(right: SIMD4(frame.right, 0), up: SIMD4(frame.up, 0), forward: SIMD4(frame.forward, 0), position: SIMD4(frame.position, 1),
                 scale: 1 / scene.lens.tangent, viewport: SIMD2(Float(texture.width), Float(texture.height)),
                 marksUncertainty: marksUncertainty ? 1 : 0, hatchPeriod: hatchPeriod)
        }
        if !scene.hasFront {
            try encodeSplats(scene, order: scene.sourceOrder, view: view(GaussianViewFrame(camera: GaussianCamera()), scene.front.light),
                             into: scene.front, command: command)
            scene.hasFront = true
            self.scene = scene
        }
        var uniforms = view(frame, target)
        try encodeSplats(scene, order: scene.order, view: uniforms, into: layers, command: command)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { throw RendererError.outOfMemory }
        encoder.setRenderPipelineState(resources.final)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<View>.stride, index: 0)
        for (index, texture) in [layers.light, layers.depth, scene.front.depth].enumerated() { encoder.setFragmentTexture(texture, index: index) }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return command
    }

    func clear() {
        scene = nil
        layers = nil
    }

    private func encodeSplats(_ scene: LoadedScene, order: MTLBuffer, view: View, into layers: Layers, command: MTLCommandBuffer) throws {
        let pass = MTLRenderPassDescriptor()
        for (index, texture) in [layers.light, layers.depth].enumerated() {
            pass.colorAttachments[index].texture = texture
            pass.colorAttachments[index].loadAction = .clear
            pass.colorAttachments[index].storeAction = .store
            pass.colorAttachments[index].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        }
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { throw RendererError.outOfMemory }
        var view = view
        encoder.setRenderPipelineState(scene.isCloud ? resources.cloud : resources.surface)
        encoder.setVertexBuffer(scene.splats, offset: 0, index: 0)
        encoder.setVertexBuffer(order, offset: 0, index: 1)
        encoder.setVertexBytes(&view, length: MemoryLayout<View>.stride, index: 2)
        if let source = scene.source { encoder.setFragmentTexture(source, index: 0) }
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: scene.count)
        encoder.endEncoding()
    }

    // MARK: Memory

    private func makeBuffer<Element>(_ elements: [Element]) -> MTLBuffer? {
        elements.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress, !bytes.isEmpty else { return nil }
            return resources.device.makeBuffer(bytes: base, length: bytes.count, options: .storageModeShared)
        }
    }

    private func makeLayers(width: Int, height: Int) -> Layers? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        guard let light = resources.device.makeTexture(descriptor: descriptor), let depth = resources.device.makeTexture(descriptor: descriptor)
        else { return nil }
        return Layers(light: light, depth: depth)
    }

    /// Depth splats sample the full-resolution frame, so detail is not limited to the depth grid.
    private func makeTexture(_ image: CGImage) -> MTLTexture? {
        let width = image.width, height = image.height
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = rgba.withUnsafeMutableBytes { bytes -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        // The sRGB format makes the sampler return linear light.
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard drawn, let texture = resources.device.makeTexture(descriptor: descriptor) else { return nil }
        rgba.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: base, bytesPerRow: width * 4)
        }
        return texture
    }
}
