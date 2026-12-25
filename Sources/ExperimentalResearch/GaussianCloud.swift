import Foundation

/// Splats with their own colour and extent, as the SHARP model predicts them from one frame.
/// The model also redraws visible surfaces and invents hidden ones; `GaussianEvidence` decides per
/// displayed pixel whether the recording camera could see it.
public struct GaussianCloud: Sendable {
    public enum InputError: Error, Equatable {
        case invalidDimensions
        case invalidSamples
    }

    /// Mirrors `GaussianSplat` in the shader source: 48 bytes without padding.
    public struct Splat: Sendable {
        /// Position in x right, y up, z away from the recording camera; opacity in w.
        public let positionOpacity: SIMD4<Float>
        // Upper triangle of the covariance.
        public let xx, xy, xz, yy, yz, zz: Float
        /// Linear light, 0...65,535; w is 65,535 beside an occlusion edge, otherwise 0.
        public let color: SIMD4<UInt16>
    }

    /// Raw network output. Positions already contain the depth: (x·z, y·z, z) with x and y in
    /// -1...1 from the top left. Rotations are quaternions (w, x, y, z); colours are linear light.
    /// Splats are stored layer by layer, each layer row by row.
    public struct Prediction {
        public static let columns = 768
        public static let rows = 768
        public let positions: UnsafeBufferPointer<Float>
        public let scales: UnsafeBufferPointer<Float>
        public let rotations: UnsafeBufferPointer<Float>
        public let colors: UnsafeBufferPointer<Float>
        public let opacities: UnsafeBufferPointer<Float>

        public init(positions: UnsafeBufferPointer<Float>, scales: UnsafeBufferPointer<Float>, rotations: UnsafeBufferPointer<Float>,
                    colors: UnsafeBufferPointer<Float>, opacities: UnsafeBufferPointer<Float>) {
            self.positions = positions
            self.scales = scales
            self.rotations = rotations
            self.colors = colors
            self.opacities = opacities
        }
    }

    public static let maximumSplatCount = 1_500_000
    /// Fainter splats change no 8-bit value.
    static let minimumOpacity: Float = 0.004

    public let splats: [Splat]
    public let lens: GaussianLens
    /// Robust depth range in display units.
    public let depthRange: ClosedRange<Float>

    /// Unprojects the prediction with the lens and scales it, so that the middle of the robust
    /// depth range lies at the display focus. The camera limits then mean the same share of the
    /// viewing distance for every scene. The scale is estimated by the model, not measured.
    public static func make(_ prediction: Prediction, lens: GaussianLens) throws -> Self {
        let count = prediction.opacities.count
        guard count > 1, count <= maximumSplatCount, prediction.positions.count == count * 3, prediction.scales.count == count * 3,
              prediction.rotations.count == count * 4, prediction.colors.count == count * 3
        else { throw InputError.invalidDimensions }
        let sampled = stride(from: 0, to: count, by: max(1, count / 20_000)).map { prediction.positions[$0 * 3 + 2] }
            .filter { $0.isFinite && $0 > 0 }.sorted()
        guard sampled.count > 1, let near = sampled[safe: sampled.count / 20], let far = sampled[safe: sampled.count * 19 / 20] else {
            throw InputError.invalidSamples
        }
        let unit = GaussianCamera.focusDepth * (1 / near + 1 / far) / 2
        let axes = SIMD3(lens.tangent.x, -lens.tangent.y, 1) * unit
        guard unit.isFinite, unit > 0 else { throw InputError.invalidSamples }
        let jump = GaussianDepthSurface.disparityJump * (1 / near - 1 / far)
        // Neighbours in the same layer whose inverse depth differs like that of two objects.
        func isOcclusionEdge(_ index: Int) -> Bool {
            let column = index % Prediction.columns, row = index / Prediction.columns % Prediction.rows
            let own = 1 / prediction.positions[index * 3 + 2]
            func differs(_ other: Int) -> Bool { other < count && abs(1 / prediction.positions[other * 3 + 2] - own) > jump }
            return (column > 0 && differs(index - 1)) || (column < Prediction.columns - 1 && differs(index + 1))
                || (row > 0 && differs(index - Prediction.columns)) || (row < Prediction.rows - 1 && differs(index + Prediction.columns))
        }
        var splats: [Splat] = []
        splats.reserveCapacity(count)
        for index in 0..<count {
            let i = index * 3
            let opacity = prediction.opacities[index]
            let position = SIMD3(prediction.positions[i], prediction.positions[i + 1], prediction.positions[i + 2]) * axes
            guard opacity >= minimumOpacity, position.x.isFinite, position.y.isFinite, position.z.isFinite, position.z > 0 else { continue }
            let scale = SIMD3(prediction.scales[i], prediction.scales[i + 1], prediction.scales[i + 2])
            let q = SIMD4(prediction.rotations[index * 4], prediction.rotations[index * 4 + 1],
                          prediction.rotations[index * 4 + 2], prediction.rotations[index * 4 + 3])
            let norm = (q * q).sum()
            guard norm.isFinite, norm > 0, scale.x.isFinite, scale.y.isFinite, scale.z.isFinite else { continue }
            // Columns of the rotation matrix, stretched by scale and the unprojection.
            let s = 2 / norm, w = q.x, x = q.y, y = q.z, z = q.w
            let a = SIMD3(1 - s * (y * y + z * z), s * (x * y + w * z), s * (x * z - w * y)) * scale.x * axes
            let b = SIMD3(s * (x * y - w * z), 1 - s * (x * x + z * z), s * (y * z + w * x)) * scale.y * axes
            let c = SIMD3(s * (x * z + w * y), s * (y * z - w * x), 1 - s * (x * x + y * y)) * scale.z * axes
            let color = SIMD3(prediction.colors[i], prediction.colors[i + 1], prediction.colors[i + 2])
            func level(_ value: Float) -> UInt16 { value.isFinite ? UInt16(min(1, max(0, value)) * 65_535 + 0.5) : 0 }
            splats.append(Splat(
                positionOpacity: SIMD4(position, min(1, opacity)),
                xx: a.x * a.x + b.x * b.x + c.x * c.x, xy: a.x * a.y + b.x * b.y + c.x * c.y,
                xz: a.x * a.z + b.x * b.z + c.x * c.z, yy: a.y * a.y + b.y * b.y + c.y * c.y,
                yz: a.y * a.z + b.y * b.z + c.y * c.z, zz: a.z * a.z + b.z * b.z + c.z * c.z,
                color: SIMD4(level(color.x), level(color.y), level(color.z), isOcclusionEdge(index) ? 65_535 : 0)
            ))
        }
        guard splats.count > 1 else { throw InputError.invalidSamples }
        return Self(splats: splats, lens: lens, depthRange: near * unit...max(near, far) * unit)
    }

    /// Far-to-near splat indices for a view direction; moving the camera without turning it keeps them.
    public func drawOrder(forward: SIMD3<Float>) -> [UInt32] {
        splats.withUnsafeBufferPointer { splats in
            GaussianDrawOrder.farToNear(count: splats.count) { index in
                let position = splats[index].positionOpacity
                return position.x * forward.x + position.y * forward.y + position.z * forward.z
            }
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
