import Foundation

struct FrameSampleRect: Sendable {
    let x: Int
    let y: Int
    let width: Int
    let height: Int
}

struct FrameLuminanceBuffer: Sendable {
    let values: [Double]
    let width: Int
    let height: Int

    func mean(in rect: FrameSampleRect) -> Double {
        let xRange = clampedRange(start: rect.x, length: rect.width, limit: width)
        let yRange = clampedRange(start: rect.y, length: rect.height, limit: height)
        guard !xRange.isEmpty, !yRange.isEmpty else { return 0 }

        var sum = 0.0
        var count = 0
        for y in yRange {
            let row = y * width
            for x in xRange {
                sum += values[row + x]
                count += 1
            }
        }
        return safeRatio(sum, Double(count))
    }

    /// Mean of the matching samples; nil when none matches.
    func mean(in rect: FrameSampleRect, where predicate: (Double) -> Bool) -> Double? {
        let xRange = clampedRange(start: rect.x, length: rect.width, limit: width)
        let yRange = clampedRange(start: rect.y, length: rect.height, limit: height)
        var sum = 0.0
        var count = 0
        for y in yRange {
            let row = y * width
            for x in xRange where predicate(values[row + x]) {
                sum += values[row + x]
                count += 1
            }
        }
        return count > 0 ? sum / Double(count) : nil
    }

    func matchingFraction(
        in rect: FrameSampleRect,
        predicate: (Double) -> Bool
    ) -> Double {
        let xRange = clampedRange(start: rect.x, length: rect.width, limit: width)
        let yRange = clampedRange(start: rect.y, length: rect.height, limit: height)
        var matches = 0
        var total = 0
        for y in yRange {
            let row = y * width
            for x in xRange {
                total += 1
                if predicate(values[row + x]) { matches += 1 }
            }
        }
        return safeRatio(Double(matches), Double(total))
    }

    private func clampedRange(start: Int, length: Int, limit: Int) -> Range<Int> {
        max(0, start)..<min(limit, start + length)
    }

    private func safeRatio(_ numerator: Double, _ denominator: Double) -> Double {
        guard denominator > 0 else { return 0 }
        return numerator / denominator
    }
}

struct FrameRegionMetrics: Sendable {
    let average: Double
    let topBand: Double
    let bottomBand: Double
    let leftBand: Double
    let rightBand: Double
    let midMean: Double
    let midRect: FrameSampleRect
    let topRect: FrameSampleRect
    let bottomRect: FrameSampleRect
    let boardScore: Double
    let backlightScore: Double
    let horizontalImbalance: Double
    /// Edge-region brightness distance from mid-tone; not a detection of empty image areas.
    let emptyEdgeFraction: Double

    static func measure(_ frame: FrameLuminanceBuffer) -> Self {
        let topHeight = max(1, frame.height / 5)
        let sideWidth = max(1, frame.width / 6)
        let fullRect = FrameSampleRect(x: 0, y: 0, width: frame.width, height: frame.height)
        let topRect = FrameSampleRect(x: 0, y: 0, width: frame.width, height: topHeight)
        let bottomRect = FrameSampleRect(
            x: 0,
            y: frame.height - topHeight,
            width: frame.width,
            height: topHeight
        )
        let leftRect = FrameSampleRect(x: 0, y: 0, width: sideWidth, height: frame.height)
        let rightRect = FrameSampleRect(
            x: frame.width - sideWidth,
            y: 0,
            width: sideWidth,
            height: frame.height
        )
        let midRect = FrameSampleRect(
            x: frame.width / 6,
            y: frame.height / 4,
            width: (frame.width * 2) / 3,
            height: frame.height / 2
        )
        let input = FrameRegionInput(
            average: frame.mean(in: fullRect),
            bands: FrameRegionBands(
                top: frame.mean(in: topRect),
                bottom: frame.mean(in: bottomRect),
                left: frame.mean(in: leftRect),
                right: frame.mean(in: rightRect)
            ),
            midMean: frame.mean(in: midRect),
            backlightScore: backlightScore(frame, fullRect: fullRect, midRect: midRect),
            rects: FrameRegionRects(mid: midRect, top: topRect, bottom: bottomRect)
        )
        return assemble(input)
    }

    /// Blown highlights somewhere and a dark remainder in the middle of the image. Brightness alone
    /// cannot tell a window behind the class from a lit screen in a dark room or lamps above a dark
    /// board, so this is a reason to look, never a reason to block.
    private static func backlightScore(
        _ frame: FrameLuminanceBuffer,
        fullRect: FrameSampleRect,
        midRect: FrameSampleRect
    ) -> Double {
        let blown = frame.matchingFraction(in: fullRect) { $0 > 0.92 }
        let subjectMean = frame.mean(in: midRect) { $0 <= 0.92 } ?? 1
        return min(1, max(0, (0.45 - subjectMean) / 0.30)) * min(1, max(0, blown / 0.10))
    }

    private static func assemble(_ input: FrameRegionInput) -> Self {
        let bands = input.bands
        let midMean = input.midMean
        let surround = (bands.top + bands.bottom + bands.left + bands.right) / 4.0
        let darkBoard = max(0, surround - midMean)
        let brightBoard = max(0, midMean - surround)
        let boardScore = min(1, max(darkBoard, brightBoard) * 3.5)
        let edgeMean = surround
        return Self(
            average: input.average,
            topBand: bands.top,
            bottomBand: bands.bottom,
            leftBand: bands.left,
            rightBand: bands.right,
            midMean: midMean,
            midRect: input.rects.mid,
            topRect: input.rects.top,
            bottomRect: input.rects.bottom,
            boardScore: boardScore,
            backlightScore: input.backlightScore,
            horizontalImbalance: abs(bands.left - bands.right),
            emptyEdgeFraction: min(1, abs(edgeMean - 0.5) * 1.5 + (1 - boardScore) * 0.2)
        )
    }
}

private struct FrameRegionBands: Sendable {
    let top: Double
    let bottom: Double
    let left: Double
    let right: Double
}

private struct FrameRegionRects: Sendable {
    let mid: FrameSampleRect
    let top: FrameSampleRect
    let bottom: FrameSampleRect
}

private struct FrameRegionInput: Sendable {
    let average: Double
    let bands: FrameRegionBands
    let midMean: Double
    let backlightScore: Double
    let rects: FrameRegionRects
}

struct FrameExposureMetrics: Sendable {
    let ceilingFraction: Double
    let floorFraction: Double
    let globalContrast: Double
    let clippedHighlightFraction: Double
    let clippedShadowFraction: Double
    let midBandVariance: Double
    let edgeEnergy: Double

    static func measure(
        _ frame: FrameLuminanceBuffer,
        regions: FrameRegionMetrics
    ) -> Self {
        let scan = scanGlobal(frame)
        let pixelCount = Double(frame.width * frame.height)
        return Self(
            ceilingFraction: frame.matchingFraction(in: regions.topRect) { $0 > 0.72 },
            floorFraction: frame.matchingFraction(in: regions.bottomRect) { $0 < 0.38 },
            globalContrast: max(0, scan.percentile(0.95) - scan.percentile(0.05)),
            clippedHighlightFraction: safeRatio(Double(scan.highlightCount), pixelCount),
            clippedShadowFraction: safeRatio(Double(scan.shadowCount), pixelCount),
            midBandVariance: midBandVariance(frame, regions: regions),
            edgeEnergy: horizontalEdgeEnergy(frame)
        )
    }

    private static func scanGlobal(_ frame: FrameLuminanceBuffer) -> FrameGlobalScan {
        var result = FrameGlobalScan()
        for y in 0..<frame.height {
            let row = y * frame.width
            for x in 0..<frame.width {
                let value = frame.values[row + x]
                result.count(value)
                if value > 0.92 { result.highlightCount += 1 }
                if value < 0.08 { result.shadowCount += 1 }
            }
        }
        return result
    }

    private static func midBandVariance(
        _ frame: FrameLuminanceBuffer,
        regions: FrameRegionMetrics
    ) -> Double {
        var sum = 0.0
        var count = 0
        let rect = regions.midRect
        for y in rect.y..<(rect.y + rect.height) {
            let row = y * frame.width
            for x in rect.x..<(rect.x + rect.width) {
                let delta = frame.values[row + x] - regions.midMean
                sum += delta * delta
                count += 1
            }
        }
        return safeRatio(sum, Double(count))
    }

    private static func horizontalEdgeEnergy(_ frame: FrameLuminanceBuffer) -> Double {
        var sum = 0.0
        var count = 0
        for y in 0..<frame.height {
            let row = y * frame.width
            for x in 0..<(frame.width - 1) {
                sum += abs(frame.values[row + x + 1] - frame.values[row + x])
                count += 1
            }
        }
        return safeRatio(sum, Double(count))
    }

    private static func safeRatio(_ numerator: Double, _ denominator: Double) -> Double {
        guard denominator > 0 else { return 0 }
        return numerator / denominator
    }
}

private struct FrameGlobalScan: Sendable {
    var histogram = [Int](repeating: 0, count: 64)
    var highlightCount = 0
    var shadowCount = 0

    mutating func count(_ value: Double) {
        guard value.isFinite else { return }
        histogram[Int(min(63, max(0, value * 64)))] += 1
    }

    /// Bin center of the requested percentile, so single outlier pixels do not set the contrast.
    func percentile(_ fraction: Double) -> Double {
        let target = fraction * Double(histogram.reduce(0, +))
        var seen = 0
        for (bin, count) in histogram.enumerated() {
            seen += count
            if count > 0, Double(seen) >= target { return (Double(bin) + 0.5) / 64 }
        }
        return 0
    }
}
