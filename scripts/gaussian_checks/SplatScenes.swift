import ExperimentalResearch
import Foundation
import simd

/// CPU counterpart of the renderer: footprints, layers and the final pass with the hatching.
struct SplatScene {
    static let hatch = SIMD3<Float>(0.055, 0.065, 0.08) * 0.65 + SIMD3<Float>(0.36, 0.38, 0.42) * 0.35

    let splats: GaussianScene
    /// The recorded frame in linear light; depth splats take their colour from it.
    let source: SampledImage
    /// Depth of the first surface as the recording camera sees it, 0 without one.
    let front: (width: Int, height: Int, depth: [Float])

    var lens: GaussianLens { splats.lens }

    init(_ splats: GaussianScene, source: SampledImage) {
        // The size that the renderer uses.
        let tangent = splats.lens.tangent, longer = max(tangent.x, tangent.y)
        let width = max(1, Int(960 * tangent.x / longer)), height = max(1, Int(960 * tangent.y / longer))
        self.splats = splats
        self.source = source
        let layers = Self.layers(splats, source: source, view: FixtureCamera(), width: width, height: height)
        front = (width, height, zip(layers.depth, layers.alpha).map { $1 > 0.5 ? $0 / $1 : 0 })
    }

    func layers(_ view: FixtureCamera, width: Int, height: Int) -> SplatLayers {
        Self.layers(splats, source: source, view: view, width: width, height: height)
    }

    private static func layers(_ splats: GaussianScene, source: SampledImage, view: FixtureCamera, width: Int, height: Int) -> SplatLayers {
        let half = SIMD2(Float(width), Float(height)) / 2
        switch splats {
        case let .surface(surface):
            let frame = GaussianViewFrame(right: view.right, up: view.up, forward: view.forward, position: view.position)
            let flip = SIMD2(half.x, -half.y)
            let footprints = GaussianProjection.project(surface, frame: frame).map { point -> SplatFootprint? in
                var footprint = SplatFootprint(center: SIMD2(point.x, point.y) * flip + half, axisU: point.axisU * flip, axisV: point.axisV * flip)
                footprint?.opacity = point.point.opacity
                footprint?.depth = point.cameraDepth
                footprint?.texture = (point.point.textureCenter, point.point.textureStep)
                footprint?.uncertainty = GaussianEvidence.uncertainty(stretch: point.stretch, isOcclusionEdge: point.point.isOcclusionEdge)
                return footprint
            }
            return rasterize(footprints, order: Array(0..<UInt32(footprints.count)), width: width, height: height, source: source)
        case let .cloud(cloud):
            let scale = SIMD2(half.x, -half.y) / cloud.lens.tangent
            let footprints = cloud.splats.map { footprint($0, view: view, scale: scale, half: half) }
            return rasterize(footprints, order: cloud.drawOrder(forward: view.forward), width: width, height: height, source: nil)
        }
    }

    private static func footprint(_ splat: GaussianCloud.Splat, view: FixtureCamera, scale: SIMD2<Float>, half: SIMD2<Float>) -> SplatFootprint? {
        let position = splat.positionOpacity
        let delta = SIMD3(position.x, position.y, position.z) - view.position
        let depth = simd_dot(delta, view.forward)
        guard depth > GaussianProjection.nearClip else { return nil }
        let lateral = SIMD2(simd_dot(delta, view.right), simd_dot(delta, view.up)) / depth
        // Rows of the projection's Jacobian in world axes.
        let u = scale.x / depth * (view.right - lateral.x * view.forward), v = scale.y / depth * (view.up - lateral.y * view.forward)
        func spread(_ axis: SIMD3<Float>) -> SIMD3<Float> {
            SIMD3(simd_dot(SIMD3(splat.xx, splat.xy, splat.xz), axis), simd_dot(SIMD3(splat.xy, splat.yy, splat.yz), axis),
                  simd_dot(SIMD3(splat.xz, splat.yz, splat.zz), axis))
        }
        let uu = simd_dot(u, spread(u)) + GaussianProjection.minimumVariance, uv = simd_dot(u, spread(v)), vv = simd_dot(v, spread(v)) + GaussianProjection.minimumVariance
        // Cholesky factor: any square root of the covariance spans the same Gaussian.
        let a = uu.squareRoot(), b = uv / a, c = max(1e-6, vv - b * b).squareRoot()
        var footprint = SplatFootprint(center: lateral * scale + half, axisU: SIMD2(a, b), axisV: SIMD2(0, c))
        footprint?.opacity = position.w
        footprint?.depth = depth
        footprint?.color = SIMD3(Float(splat.color.x), Float(splat.color.y), Float(splat.color.z)) / 65_535
        // The recording camera sits at the origin and looks along z.
        let sourceU = scale.x / position.z * SIMD3(1, 0, -position.x / position.z), sourceV = scale.y / position.z * SIMD3(0, 1, -position.y / position.z)
        let recorded = (simd_dot(sourceU, spread(sourceU)) + GaussianProjection.minimumVariance) * (simd_dot(sourceV, spread(sourceV)) + GaussianProjection.minimumVariance)
            - pow(simd_dot(sourceU, spread(sourceV)), 2)
        footprint?.uncertainty = GaussianEvidence.uncertainty(stretch: ((uu * vv - uv * uv) / max(recorded, 1e-12)).squareRoot(), isOcclusionEdge: splat.color.w > 0)
        return footprint
    }

    /// Final pass: display colours with hatching wherever the recording has no picture. Without a
    /// `hatchPeriod` the hatch is its mean colour, so that stripes do not enter the quality measures.
    /// `testsRecording: false` leaves out the test whether the recording camera saw a point.
    func composed(_ view: FixtureCamera, width: Int, height: Int, hatchPeriod: Float? = nil,
                  marksUncertainty: Bool = false, testsRecording: Bool = true) -> (image: [SIMD3<Float>], hatched: [Float]) {
        let layers = layers(view, width: width, height: height), lens = lens
        let image = SharedBuffer(repeating: Self.hatch, count: width * height), hatched = SharedBuffer(repeating: Float(1), count: width * height)
        defer { image.release(); hatched.release() }
        DispatchQueue.concurrentPerform(iterations: height) { row in
            for column in 0..<width {
                let index = row * width + column, alpha = layers.alpha[index]
                let hatch = Self.hatch(column: column, row: row, period: hatchPeriod)
                image.base[index] = hatch
                guard alpha > 0.01 else { continue }
                let position = SIMD2((Float(column) + 0.5) / Float(width) * 2 - 1, 1 - (Float(row) + 0.5) / Float(height) * 2) * lens.tangent
                let depth = layers.depth[index] / alpha
                let point = view.position + depth * (view.forward + position.x * view.right + position.y * view.up)
                let share = alpha * (testsRecording ? recordedShare(point, lens: lens) : 1)
                let light = layers.color[index] / alpha
                var color = SIMD3(ClassroomFixture.encode(light.x), ClassroomFixture.encode(light.y), ClassroomFixture.encode(light.z))
                if marksUncertainty { color += (SIMD3(1, 0.62, 0) - color) * (layers.uncertainty[index] / alpha * 0.65) }
                let visible = GaussianEvidence.ramp(share, in: GaussianEvidence.hatchFade)
                image.base[index] = hatch * (1 - visible) + color * visible
                hatched.base[index] = 1 - share
            }
        }
        return (image.array, hatched.array)
    }

    private static func hatch(column: Int, row: Int, period: Float?) -> SIMD3<Float> {
        guard let period else { return hatch }
        let stripe = fmod(Float(column + row) + 1, period) < period * 0.35
        return stripe ? SIMD3(0.36, 0.38, 0.42) : SIMD3(0.055, 0.065, 0.08)
    }

    private func recordedShare(_ point: SIMD3<Float>, lens: GaussianLens) -> Float {
        guard point.z > 0 else { return 0 }
        let uv = SIMD2(point.x / (point.z * lens.tangent.x) + 1, 1 - point.y / (point.z * lens.tangent.y)) / 2
        guard uv.x >= 0, uv.x < 1, uv.y >= 0, uv.y < 1 else { return 0 }
        return GaussianEvidence.recordedShare(depth: point.z, front: front.depth[Int(uv.y * Float(front.height)) * front.width + Int(uv.x * Float(front.width))])
    }

    /// Metres to scene units: least-squares fit of horizontal parallax against the known depth.
    func unitsPerMetre(_ truth: FixtureView, tangent: SIMD2<Float>) -> Float {
        var mixed: Float = 0, own: Float = 0
        for row in stride(from: 1, to: front.height, by: 3) {
            for column in stride(from: 1, to: front.width, by: 3) {
                let depth = front.depth[row * front.width + column]
                guard depth > 0 else { continue }
                let index = row * truth.height / front.height * truth.width + column * truth.width / front.width
                let shift = 1 / (depth * lens.tangent.x)
                mixed += shift / (truth.depth[index] * tangent.x)
                own += shift * shift
            }
        }
        return mixed / own
    }
}
