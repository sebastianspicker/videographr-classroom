import Foundation
import simd

/// One projected Gaussian in pixels. The CPU counterpart of what the vertex shaders emit.
struct SplatFootprint {
    var center: SIMD2<Float>
    /// Rows of the matrix from pixel offsets to standard-deviation units.
    var inverse: (SIMD2<Float>, SIMD2<Float>)
    /// Half of the bounding box in pixels.
    var extent: SIMD2<Float>
    var opacity: Float
    var depth: Float
    var uncertainty: Float
    /// Linear light; ignored when `texture` is set.
    var color: SIMD3<Float>
    /// Source texture coordinate and its change per standard deviation.
    var texture: (center: SIMD2<Float>, step: SIMD2<Float>)?

    /// Footprint of the square spanned by two pixel-space axes of one standard deviation.
    init?(center: SIMD2<Float>, axisU: SIMD2<Float>, axisV: SIMD2<Float>, reach: Float = 3) {
        let determinant = axisU.x * axisV.y - axisU.y * axisV.x
        guard determinant.isFinite, abs(determinant) > 1e-9 else { return nil }
        self.center = center
        inverse = (SIMD2(axisV.y, -axisV.x) / determinant, SIMD2(-axisU.y, axisU.x) / determinant)
        extent = reach * (abs(axisU) + abs(axisV))
        opacity = 1
        depth = 1
        uncertainty = 0
        color = SIMD3()
    }
}

/// Image with colours in linear light or display values, sampled like a clamped bilinear texture.
struct SampledImage {
    let width: Int
    let height: Int
    let pixels: [SIMD3<Float>]

    func sample(_ uv: SIMD2<Float>) -> SIMD3<Float> {
        let position = uv * SIMD2(Float(width), Float(height)) - 0.5
        let base = position.rounded(.down), fraction = position - base
        guard base.x.isFinite, base.y.isFinite, abs(base.x) < 1e6, abs(base.y) < 1e6 else { return SIMD3() }
        let left = min(width - 1, max(0, Int(base.x))), right = min(width - 1, max(0, Int(base.x) + 1))
        let top = min(height - 1, max(0, Int(base.y))) * width, bottom = min(height - 1, max(0, Int(base.y) + 1)) * width
        let upper = pixels[top + left] * (1 - fraction.x) + pixels[top + right] * fraction.x
        let lower = pixels[bottom + left] * (1 - fraction.x) + pixels[bottom + right] * fraction.x
        return upper * (1 - fraction.y) + lower * fraction.y
    }

    /// Halved with a box filter, like one mipmap level.
    func halved() -> SampledImage {
        let w = max(1, width / 2), h = max(1, height / 2)
        var result = [SIMD3<Float>](repeating: SIMD3(), count: w * h)
        for row in 0..<h {
            for column in 0..<w {
                let r = min(height - 1, row * 2 + 1) * width, t = row * 2 * width, c = min(width - 1, column * 2 + 1)
                result[row * w + column] = (pixels[t + column * 2] + pixels[t + c] + pixels[r + column * 2] + pixels[r + c]) / 4
            }
        }
        return SampledImage(width: w, height: h, pixels: result)
    }
}

/// Accumulated premultiplied layers of one view.
struct SplatLayers {
    let width: Int
    let height: Int
    var color: [SIMD3<Float>]
    var alpha: [Float]
    /// Opacity-weighted camera depth and uncertainty.
    var depth: [Float]
    var uncertainty: [Float]
}

/// Far-to-near compositing of `footprints` in the given order. Rows are split into bands, and each
/// band draws all footprints in order, so the result does not depend on the number of cores.
func rasterize(_ footprints: [SplatFootprint?], order: [UInt32], width: Int, height: Int, source: SampledImage?) -> SplatLayers {
    let color = SharedBuffer(repeating: SIMD4<Float>(), count: width * height)
    let extra = SharedBuffer(repeating: SIMD2<Float>(), count: width * height)
    defer { color.release(); extra.release() }
    let bands = 24
    DispatchQueue.concurrentPerform(iterations: bands) { band in
        let first = height * band / bands, last = height * (band + 1) / bands - 1
        footprints.withUnsafeBufferPointer { footprints in
            for index in order {
                guard let splat = footprints[Int(index)] else { continue }
                let top = max(Float(first), splat.center.y - splat.extent.y - 0.5), bottom = min(Float(last), splat.center.y + splat.extent.y - 0.5)
                let left = max(0, splat.center.x - splat.extent.x - 0.5), right = min(Float(width - 1), splat.center.x + splat.extent.x - 0.5)
                guard top <= bottom, left <= right else { continue }
                for row in Int(top.rounded(.up))...max(Int(top.rounded(.up)), Int(bottom)) where row <= last {
                    for column in Int(left.rounded(.up))...max(Int(left.rounded(.up)), Int(right)) where column < width {
                        let offset = SIMD2(Float(column) + 0.5, Float(row) + 0.5) - splat.center
                        let local = SIMD2(simd_dot(splat.inverse.0, offset), simd_dot(splat.inverse.1, offset))
                        guard abs(local.x) <= 3, abs(local.y) <= 3 else { continue }
                        let alpha = splat.opacity * exp(-0.5 * simd_dot(local, local))
                        var value = splat.color
                        if let texture = splat.texture, let source { value = source.sample(texture.center + local * texture.step) }
                        let pixel = row * width + column
                        color.base[pixel] = SIMD4(value * alpha, alpha) + color.base[pixel] * (1 - alpha)
                        extra.base[pixel] = SIMD2(splat.depth, splat.uncertainty) * alpha + extra.base[pixel] * (1 - alpha)
                    }
                }
            }
        }
    }
    let colors = color.array, extras = extra.array
    return SplatLayers(width: width, height: height, color: colors.map { SIMD3($0.x, $0.y, $0.z) }, alpha: colors.map(\.w),
                       depth: extras.map(\.x), uncertainty: extras.map(\.y))
}

// MARK: Measures

struct ViewQuality {
    var psnr = 0.0
    var ssim = 0.0
    /// PSNR within a few pixels of a depth edge.
    var edgePSNR = 0.0
    /// Share of truly unrecorded pixels that are shown as if recorded.
    var missedHatch = 0.0
    /// The same for surfaces hidden behind something. Outside the recorded frame the hatch is easy.
    var missedBehind = 0.0
    /// Like `missedHatch`, but without any hatching within eight pixels: not a shifted outline but a missing area.
    var unmarked = 0.0
    /// Share of recorded pixels that are hatched.
    var falseHatch = 0.0

    mutating func add(_ other: ViewQuality, share: Double) {
        psnr += other.psnr * share
        ssim += other.ssim * share
        edgePSNR += other.edgePSNR * share
        missedHatch += other.missedHatch * share
        missedBehind += other.missedBehind * share
        unmarked += other.unmarked * share
        falseHatch += other.falseHatch * share
    }
}

/// `image` holds display colours as a person sees them, `hatched` the share of hatching per pixel.
/// Colours count in recorded areas only; a two-pixel band around the mask border counts nowhere.
func measure(_ image: [SIMD3<Float>], hatched: [Float], truth: FixtureView) -> ViewQuality {
    let width = truth.width, height = truth.height
    func grow(_ mask: [Bool], by radius: Int) -> [Bool] {
        // Rows first, then columns: the same square as one pass over both.
        var wide = mask, result = mask
        for row in 0..<height {
            for column in 0..<width where mask[row * width + column] {
                for c in max(0, column - radius)...min(width - 1, column + radius) { wide[row * width + c] = true }
            }
        }
        for row in 0..<height {
            for column in 0..<width where wide[row * width + column] {
                for r in max(0, row - radius)...min(height - 1, row + radius) { result[r * width + column] = true }
            }
        }
        return result
    }
    let nearUnrecorded = grow(truth.recorded.map { !$0 }, by: 2), nearRecorded = grow(truth.recorded, by: 2)
    var jumps = [Bool](repeating: false, count: width * height)
    for row in 0..<height - 1 {
        for column in 0..<width - 1 {
            let index = row * width + column, depth = truth.depth[index]
            let largest = max(abs(truth.depth[index + 1] - depth), abs(truth.depth[index + width] - depth))
            jumps[index] = largest > depth * 0.08
        }
    }
    let edges = grow(jumps, by: 4), nearHatch = grow(hatched.map { $0 > 0.5 }, by: 8)
    var error = 0.0, count = 0.0, edgeError = 0.0, edgeCount = 0.0
    var behind = 0.0, missedBehind = 0.0, missed = 0.0, unmarked = 0.0, unrecorded = 0.0, wrong = 0.0, recorded = 0.0
    for index in 0..<width * height {
        if !nearUnrecorded[index] {
            let difference = image[index] - truth.color[index]
            let square = Double(simd_dot(difference, difference)) / 3
            error += square
            count += 1
            recorded += 1
            if hatched[index] > 0.5 { wrong += 1 }
            if edges[index] { edgeError += square; edgeCount += 1 }
        } else if !nearRecorded[index] {
            unrecorded += 1
            if hatched[index] <= 0.5 { missed += 1 }
            if truth.framed[index] {
                behind += 1
                if hatched[index] <= 0.5 { missedBehind += 1 }
            }
            if !nearHatch[index] { unmarked += 1 }
        }
    }
    func decibels(_ error: Double, _ count: Double) -> Double { -10 * log10(max(1e-9, error / max(1, count))) }
    return ViewQuality(psnr: decibels(error, count), ssim: structure(image, truth: truth, skip: nearUnrecorded),
                       edgePSNR: decibels(edgeError, edgeCount), missedHatch: missed / max(1, unrecorded),
                       missedBehind: missedBehind / max(1, behind),
                       unmarked: unmarked / max(1, unrecorded), falseHatch: wrong / max(1, recorded))
}

/// Mean SSIM of luma in 8×8 windows that contain recorded pixels only.
private func structure(_ image: [SIMD3<Float>], truth: FixtureView, skip: [Bool]) -> Double {
    let size = 8, weights = SIMD3<Float>(0.299, 0.587, 0.114)
    var total = 0.0, windows = 0.0
    for row in stride(from: 0, through: truth.height - size, by: 2) {
        for column in stride(from: 0, through: truth.width - size, by: 2) {
            var a = 0.0, b = 0.0, aa = 0.0, bb = 0.0, ab = 0.0, usable = true
            window: for r in row..<row + size {
                for c in column..<column + size {
                    let index = r * truth.width + c
                    if skip[index] { usable = false; break window }
                    let x = Double(simd_dot(image[index], weights)), y = Double(simd_dot(truth.color[index], weights))
                    a += x; b += y; aa += x * x; bb += y * y; ab += x * y
                }
            }
            guard usable else { continue }
            let n = Double(size * size)
            a /= n; b /= n
            let varianceA = aa / n - a * a, varianceB = bb / n - b * b, covariance = ab / n - a * b
            total += (2 * a * b + 0.0001) * (2 * covariance + 0.0009) / ((a * a + b * b + 0.0001) * (varianceA + varianceB + 0.0009))
            windows += 1
        }
    }
    return total / max(1, windows)
}
